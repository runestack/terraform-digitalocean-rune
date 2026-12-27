# ---------------------------------------------------------------
# terraform-digitalocean-rune
#
# Provisions a single DigitalOcean droplet running the Rune server
# (`runed`). Cloud-init installs Rune via the upstream installer
# script and writes a runefile.toml shaped by this module's inputs.
#
# Optional bootstrap (var.bootstrap = true) SSHes in once the
# droplet is reachable, runs `rune admin bootstrap`, copies the
# token locally, and emits the `rune login` command as an output.
# ---------------------------------------------------------------

locals {
  name = var.name != "" ? var.name : "rune-${var.environment}"

  # Sorted KEY=VALUE lines for /etc/rune/runed.env. Sorting keeps
  # the rendered user_data stable across applies when var iteration
  # order differs. The values are quoted, with the four characters escaped
  # that systemd reads specially inside double quotes.
  runed_env_file = join("\n", [
    for k in sort(keys(var.runed_environment)) :
    "${k}=\"${replace(var.runed_environment[k], "/([\"\\\\$`])/", "\\$1")}\""
  ])

  # Whether rune_version is a release tag, v0.0.1-dev.155 or newer. The
  # installer is fetched from that tag, so a branch name or "latest" would run
  # whatever it holds at boot time. Older releases have known vulnerabilities:
  # GHSA-gx7f-hvxj-966q, GHSA-gj8v-9w99-hx4v, and in gRPC GHSA-vp52-pcj8-j9qc.
  # Only the shapes Rune releases, vX.Y.Z with -dev.N or -rc.N or neither, and
  # no leading zeros: anything else names no release and would fail at boot.
  rune_dev_build = try(tonumber(regex("^v0\\.0\\.1-dev\\.(0|[1-9][0-9]*)$", var.rune_version)[0]), null)
  rune_version_ok = (
    local.rune_dev_build != null
    ? coalesce(local.rune_dev_build, 0) >= 155
    : can(regex("^v(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)(-(dev|rc)\\.(0|[1-9][0-9]*))?$", var.rune_version)) && !startswith(var.rune_version, "v0.0.0")
  )

  # The user_data script is rendered with module inputs. Cloud-init
  # is at-most-once: changing user_data does NOT re-run on existing
  # droplets, so changes here only take effect on a fresh apply.
  user_data = templatefile("${path.module}/templates/user_data.sh.tftpl", {
    rune_version      = var.rune_version
    runefile          = local.runefile
    runed_environment = local.runed_env_file
  })

  # jsonencode leaves the DEL character as it is, and TOML allows it only escaped.
  runefile = replace(templatefile("${path.module}/templates/runefile.toml.tftpl", {
    grpc_address      = ":${var.grpc_port}"
    http_address      = ":${var.http_port}"
    enable_tls        = var.enable_tls
    cluster_cidr      = var.cluster_cidr
    node_role         = var.node_role
    log_level         = var.log_level
    log_format        = var.log_format
    metrics_addr      = var.metrics_addr
    acme_email        = var.acme_email
    docker_registries = var.docker_registries
  }), "\u007f", "\\u007f")
}

resource "digitalocean_droplet" "this" {
  name     = local.name
  image    = var.image
  region   = var.region
  size     = var.droplet_size
  ssh_keys = var.ssh_key_ids

  monitoring = var.enable_monitoring
  backups    = var.enable_backups
  ipv6       = var.enable_ipv6

  user_data = local.user_data

  tags = concat(["rune", "rune-${var.environment}"], var.tags)

  lifecycle {
    # Cloud-init runs at-most-once per droplet, so a changed user_data
    # never re-executes on an existing host — but Terraform's default
    # is to mark the droplet for REPLACEMENT (destroy + create) on any
    # user_data drift. That would wipe /var/lib/rune (KEK, BadgerDB
    # store) and any host-local volumes, which is almost never what an
    # operator who just bumped `rune_version` actually wants.
    #
    # Ignoring user_data lets the variable advance freely in code
    # (semantically tracking the desired install) while in-place
    # upgrades happen out-of-band via `scripts/upgrade-server.sh`
    # over SSH. New droplets created from scratch still pick up the
    # current `rune_version` via the rendered template.
    #
    # To deliberately force a fresh droplet at a new version
    # (greenfield / DR rebuild), use `terraform apply -replace=...`
    # or taint the droplet — both bypass this ignore_changes.
    # A changed SSH key or image would replace the droplet too.
    ignore_changes = [user_data, ssh_keys, image]

    precondition {
      condition     = local.rune_version_ok
      error_message = "rune_version must be a release tag, v0.0.1-dev.155 or newer, written in full, such as v0.0.1-dev.155. Raising it changes nothing on an existing droplet."
    }
  }
}

resource "digitalocean_firewall" "this" {
  count = var.create_firewall ? 1 : 0

  name        = "${local.name}-fw"
  droplet_ids = [digitalocean_droplet.this.id]

  # SSH
  inbound_rule {
    protocol         = "tcp"
    port_range       = "22"
    source_addresses = var.ssh_allowed_cidrs
  }

  # rune gRPC + HTTP API
  inbound_rule {
    protocol         = "tcp"
    port_range       = tostring(var.grpc_port)
    source_addresses = var.api_allowed_cidrs
  }
  inbound_rule {
    protocol         = "tcp"
    port_range       = tostring(var.http_port)
    source_addresses = var.api_allowed_cidrs
  }

  # Edge ingress (only opened when this node terminates traffic)
  dynamic "inbound_rule" {
    for_each = var.node_role == "edge" ? [80, 443] : []
    content {
      protocol         = "tcp"
      port_range       = tostring(inbound_rule.value)
      source_addresses = var.ingress_allowed_cidrs
    }
  }

  # Extra ports the operator wants reachable (e.g. 8080 for an app)
  dynamic "inbound_rule" {
    for_each = var.extra_inbound_tcp_ports
    content {
      protocol         = "tcp"
      port_range       = tostring(inbound_rule.value)
      source_addresses = var.api_allowed_cidrs
    }
  }

  outbound_rule {
    protocol              = "tcp"
    port_range            = "1-65535"
    destination_addresses = ["0.0.0.0/0", "::/0"]
  }
  outbound_rule {
    protocol              = "udp"
    port_range            = "1-65535"
    destination_addresses = ["0.0.0.0/0", "::/0"]
  }
  outbound_rule {
    protocol              = "icmp"
    destination_addresses = ["0.0.0.0/0", "::/0"]
  }
}

resource "digitalocean_project_resources" "this" {
  count     = var.project_id != "" ? 1 : 0
  project   = var.project_id
  resources = [digitalocean_droplet.this.urn]
}
