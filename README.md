# terraform-digitalocean-rune

Provision a [Rune](https://github.com/runestack/rune) node on
DigitalOcean: droplet, firewall, cloud-init installation, and an
optional one-shot admin bootstrap.

> Open-source Terraform module. Tracks Rune releases under
> `var.rune_version`.

## Features

- **Single-droplet** provisioning with sensible defaults
  (Ubuntu 24.04, `s-2vcpu-4gb`, `lon1`).
- **Cloud-init** writes a templated `runefile.toml`, then runs
  `install-server.sh` from the tag in `var.rune_version`, which
  installs that release.
- **Edge or worker** role via `var.node_role`. Edge nodes bind
  :80/:443, open them in the firewall, and run the ACME
  orchestrator for `tls.mode = auto` services.
- **Optional bootstrap** (`var.bootstrap = true`) that waits for
  the gRPC port, runs `rune admin bootstrap`, copies the token
  locally, and emits a ready-to-paste `rune login` command as an
  output.
- **Project attachment**, **monitoring**, and **backups** toggles
  for production hygiene.

## Quick start

```hcl
module "rune" {
  source  = "runestack/rune/digitalocean"
  version = "0.1.0"

  ssh_key_ids = [data.digitalocean_ssh_key.main.id]

  node_role  = "edge"
  acme_email = "ops@example.com"
}

output "ipv4_address" {
  value = module.rune.ipv4_address
}

output "grpc_endpoint" {
  value = module.rune.grpc_endpoint
}
```

```bash
terraform init
terraform apply
```

Then point your DNS at `module.rune.ipv4_address` and SSH in to
bootstrap, or set `bootstrap = true` to do it automatically.

## Examples

| Path | What it shows |
|---|---|
| [`examples/minimal`](./examples/minimal) | Single worker node, no TLS. |
| [`examples/edge-with-tls`](./examples/edge-with-tls) | Edge node with ACME-managed TLS. |
| [`examples/with-bootstrap`](./examples/with-bootstrap) | Edge + automated `rune admin bootstrap`. |

## After `terraform apply`

If you set `bootstrap = true`, you're done — paste the
`rune_login_command` output. Otherwise:

```bash
ssh root@$(terraform output -raw ipv4_address) \
  'rune admin bootstrap --out-file /tmp/rune-admin.token'

scp root@$(terraform output -raw ipv4_address):/tmp/rune-admin.token \
  ./rune-admin.token

rune login dev \
  --server $(terraform output -raw grpc_endpoint) \
  --token-file ./rune-admin.token
```

## TLS for the API

By default the API has no TLS, so your token crosses the network
unencrypted. On a new droplet, turn TLS on for the gRPC API and the
dashboard:

```hcl
  enable_tls = true
```

The server creates a self-signed certificate, and the CLI trusts it by its
fingerprint.

**With `bootstrap = true`**, run the `rune_login_command` output. It shows the
fingerprint the server presents: confirm it only if it equals the
`tls_fingerprint` output, which was read over SSH.

The bootstrap can't check the new droplet's SSH host key. Someone who
intercepts that connection could give you a fingerprint and a token of their
own. To rule that out, open the droplet's console on DigitalOcean's website
before you log in, and compare the output with the fingerprint in `runed`'s log:

```bash
journalctl -u runed | grep fingerprint
```

The line is only there with `log_level = "info"` (the default) or `"debug"`.

**Without it**, create the token on the droplet, where the CLI has to
trust the certificate too:

```bash
rune context set local --server localhost:7863 --token none
rune context trust local --yes   # shows the fingerprint; --yes is fine on the server itself
rune admin bootstrap --out-file /tmp/rune-admin.token
```

Then copy the token to your machine, log in with `--no-verify`, and compare
the fingerprint before you confirm:

```bash
rune login dev --server $(terraform output -raw grpc_endpoint) \
  --token-file ./rune-admin.token --no-verify
rune context trust dev
```

**If a fingerprint doesn't match,** refuse it and delete the context, because
`--no-verify` has already saved the token there. The current context can't be
deleted, so create another one first:

```bash
rune context set none --server localhost:7863 --token none
rune context delete dev   # the name you logged in with
```

**On an existing droplet**, `enable_tls` changes nothing but the outputs, and
`tls_fingerprint` stays empty. Make sure it runs v0.0.1-dev.150 or newer, add
this to `/etc/rune/runefile.toml`, and restart `runed`:

```toml
[server.tls]
enabled = true
```

Every CLI then needs `rune context trust`. Compare the fingerprint it shows with
the one in the droplet's log, using the `journalctl` command above.

In CI, set the fingerprint as
[described in the docs](https://docs.runestack.io/guides/ci-deployments#a-server-with-a-self-signed-certificate).

## Dashboard

Without `enable_tls`, runed serves the dashboard and
the HTTP API on the droplet's own `127.0.0.1` only. To open them from your
machine, start an SSH tunnel:

```bash
ssh -N -L 7861:127.0.0.1:7861 root@$(terraform output -raw ipv4_address)
```

Then go to the `http_endpoint` output, `http://127.0.0.1:7861`. With another
`http_port`, use that instead of 7861.

## Cloud-init is at-most-once

Cloud-init runs **only on first boot**. Changing `var.rune_version`
or any value rendered into `runefile.toml` after the droplet exists
will NOT take effect on the running droplet. To prevent accidental
data loss, the droplet has `lifecycle { ignore_changes = [user_data, ssh_keys, image] }`
in [`main.tf`](main.tf) — bumping `var.rune_version` advances the
variable in code without triggering a destroy/recreate. Existing
droplets are upgraded out-of-band; new droplets created from scratch
still pick up the current value.

So a new version of this module, or a new `rune_version`, changes nothing
on droplets that already exist: they keep running the release they were
created with until you upgrade them.

If your configuration sets `rune_version` to a release older than the module allows,
Terraform refuses to plan until you raise it. That changes nothing on the droplet, so you
can do it before or after you upgrade the droplet. `terraform apply` never upgrades it.

But the firewall follows a changed `grpc_port`, `http_port` or `node_role` at once, while
`runed` keeps its runefile. So first make the same change in `/etc/rune/runefile.toml`
on the droplet, and run `systemctl restart runed`.

A changed `ssh_key_ids` or `image` only affects new droplets too. To change the
SSH keys of a droplet that exists, edit `/root/.ssh/authorized_keys` on it.

A changed `name`, or a changed `environment` while `name` is empty, renames the
droplet but not its hostname. The `do-volume` storage driver looks the droplet up
by its hostname, so Rune can't attach volumes anymore. Change the hostname with
it, on the droplet:

```bash
hostnamectl set-hostname <new-name>
systemctl restart runed
```

### Upgrade paths

| Scenario | Path |
| --- | --- |
| A newer Rune release on an existing droplet | First upgrade the droplet, with `rune upgrade v0.0.1-dev.155` on your machine, logged in as admin, with a CLI that is v0.0.1-dev.154 or newer too. If the droplet runs a release before v0.0.1-dev.154, or `rune upgrade` says that it isn't set up for this, run this on the droplet instead: `curl -fsSL https://raw.githubusercontent.com/runestack/rune/refs/tags/v0.0.1-dev.155/scripts/upgrade-server.sh \| sudo bash -s -- --version v0.0.1-dev.155`. Both go back to the old release if the new one doesn't start. Don't add `--refresh-unit` on a droplet made with version 0.0.9 or older of this module, even if the script suggests it: runed would then run as the `rune` user, which can't read the runefile there. Then set `rune_version` to the same release, so new droplets start there too. |
| Force a fresh droplet on a new version | `terraform apply -replace=module.rune.digitalocean_droplet.this` — bypasses `ignore_changes` and recreates. **Wipes** `/var/lib/rune` (KEK, BadgerDB store) and any host-local volumes. |
| Re-render `runefile.toml` only | Out-of-band: edit `/etc/rune/runefile.toml` on the host and `systemctl restart runed`. The TF-rendered template is only consulted on first boot. |

See the [upgrade guide on docs.runestack.io](https://docs.runestack.io/operations/upgrades/)
for the full operator walk-through.

## If the first boot fails

The log is `/var/log/user-data.log` on the droplet. cloud-init doesn't run its
script again, so neither a restart nor another `terraform apply` repairs it. Fix
the cause, then run the script yourself. It writes `/etc/rune/runefile.toml` anew, so
correct a wrong runefile in the script:

```bash
bash /var/lib/cloud/instance/scripts/part-001
```

Or start over with a new droplet, as long as there is nothing on this one yet:
`terraform apply -replace=module.rune.digitalocean_droplet.this`.

## Delete the droplet

`terraform destroy` deletes the droplet with everything on its disk: `/var/lib/rune`
(KEK, BadgerDB store) and all host-local volumes. DigitalOcean volumes that Rune
created aren't in Terraform's state. They stay, and cost money until you delete
them. The admin token file on your machine stays too, and is of no more use.

Changing `region` or `enable_monitoring`, or turning `enable_ipv6` off, deletes
the same data, because Terraform then replaces the droplet. Before you apply,
look for `must be replaced` in the plan.

## Replace the admin token

Bootstrapping works once per droplet: `rune admin bootstrap` refuses while an
admin token exists. So `terraform apply -replace` of the bootstrap step fails
on a droplet that stays. Create a new token with the current one instead:

```bash
rune admin token create --name admin-2 --subject-id root \
  --out-file ./new-admin.token
```

The droplet lists and revokes tokens only for clients on the droplet itself. So
open an SSH tunnel:

```bash
ssh -N -L 17863:127.0.0.1:7863 root@$(terraform output -raw ipv4_address)
```

With another `grpc_port`, use that instead of 7863. In another terminal, log in through
the tunnel with the new token, and revoke the old one:

```bash
rune login dev-tunnel --server localhost:17863 \
  --token-file ./new-admin.token --no-verify
rune context trust dev-tunnel  # only with enable_tls; compare the fingerprint
rune admin token list --json   # the "id" of the old one, bootstrap-admin-...
rune admin token revoke --id <id>
```

Then log in as before, but with `./new-admin.token`, and remove the tunnel's
context with `rune context delete dev-tunnel`.

## If the bootstrap step keeps failing

When the step was interrupted, or ran on a droplet that was already bootstrapped,
every apply repeats it and fails with `cluster already bootstrapped`. Don't
replace the droplet for this. Look for the token at `bootstrap_token_path` on
your machine. If it never got there, copy `/tmp/rune-admin.token` from the
droplet, and delete it there. Then tell Terraform that the step is done:

```bash
terraform untaint 'module.rune.null_resource.bootstrap[0]'
```

## Compatibility

- Terraform `>= 1.5.0`
- `digitalocean/digitalocean` provider `>= 2.40, < 3.0`
- Ubuntu 24.04 LTS (older releases may work; not supported)

## Related modules

| Cloud | Module |
|---|---|
| DigitalOcean | This repo |
| AWS | `runestack/rune/aws` |
| Hetzner Cloud | `runestack/rune/hetzner` *(planned)* |
| GCP | `runestack/rune/google` |
| Azure | `runestack/rune/azurerm` *(planned)* |

## Contributing

Issues and PRs welcome. Please run `terraform fmt -recursive` and
`terraform validate` (in the root and each `examples/*` directory)
before opening a PR; CI will block otherwise.

## License

MIT — see [LICENSE](./LICENSE).

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
|------|---------|
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.5.0 |
| <a name="requirement_digitalocean"></a> [digitalocean](#requirement\_digitalocean) | >= 2.40, < 3.0 |
| <a name="requirement_local"></a> [local](#requirement\_local) | >= 2.4 |
| <a name="requirement_null"></a> [null](#requirement\_null) | >= 3.2 |
## Providers

| Name | Version |
|------|---------|
| <a name="provider_digitalocean"></a> [digitalocean](#provider\_digitalocean) | >= 2.40, < 3.0 |
| <a name="provider_null"></a> [null](#provider\_null) | >= 3.2 |
## Resources

| Name | Type |
|------|------|
| [digitalocean_droplet.this](https://registry.terraform.io/providers/digitalocean/digitalocean/latest/docs/resources/droplet) | resource |
| [digitalocean_firewall.this](https://registry.terraform.io/providers/digitalocean/digitalocean/latest/docs/resources/firewall) | resource |
| [digitalocean_project_resources.this](https://registry.terraform.io/providers/digitalocean/digitalocean/latest/docs/resources/project_resources) | resource |
| [null_resource.bootstrap](https://registry.terraform.io/providers/hashicorp/null/latest/docs/resources/resource) | resource |
## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| <a name="input_acme_email"></a> [acme\_email](#input\_acme\_email) | Contact email for Let's Encrypt account registration. Required when node\_role = 'edge' and you intend to use tls.mode = auto/acme on services. | `string` | `""` | no |
| <a name="input_api_allowed_cidrs"></a> [api\_allowed\_cidrs](#input\_api\_allowed\_cidrs) | CIDR blocks allowed to reach the rune gRPC + HTTP API ports. | `list(string)` | <pre>[<br/>  "0.0.0.0/0",<br/>  "::/0"<br/>]</pre> | no |
| <a name="input_bootstrap"></a> [bootstrap](#input\_bootstrap) | When true, the module SSHes into the droplet after cloud-init finishes, runs `rune admin bootstrap`, copies the token to local disk, and outputs a `rune login` command. | `bool` | `false` | no |
| <a name="input_bootstrap_context_name"></a> [bootstrap\_context\_name](#input\_bootstrap\_context\_name) | CLI context name used in the emitted `rune login` command. Defaults to 'rune' when unset; the module appends '-<environment>'. | `string` | `""` | no |
| <a name="input_bootstrap_namespace"></a> [bootstrap\_namespace](#input\_bootstrap\_namespace) | Default namespace baked into the emitted `rune login` command. | `string` | `"default"` | no |
| <a name="input_bootstrap_ssh_private_key"></a> [bootstrap\_ssh\_private\_key](#input\_bootstrap\_ssh\_private\_key) | PEM-encoded SSH private key matching one of ssh\_key\_ids. Sensitive. Required when bootstrap = true. | `string` | `""` | no |
| <a name="input_bootstrap_ssh_user"></a> [bootstrap\_ssh\_user](#input\_bootstrap\_ssh\_user) | SSH user for the bootstrap step. DigitalOcean Ubuntu images use 'root'. | `string` | `"root"` | no |
| <a name="input_bootstrap_token_path"></a> [bootstrap\_token\_path](#input\_bootstrap\_token\_path) | Local path where the bootstrap admin token is written. Relative paths resolve against the consuming Terraform working directory. Don't change it once the droplet exists: that repeats the bootstrap, which the droplet refuses. | `string` | `"rune-admin.token"` | no |
| <a name="input_bootstrap_wait_timeout"></a> [bootstrap\_wait\_timeout](#input\_bootstrap\_wait\_timeout) | How long to wait for the runed gRPC port to come up before bootstrapping. Format: '<n>m' or '<n>s'. | `string` | `"10m"` | no |
| <a name="input_cluster_cidr"></a> [cluster\_cidr](#input\_cluster\_cidr) | Cluster CIDR used by the rune networking layer for service IPs. | `string` | `"10.96.0.0/16"` | no |
| <a name="input_create_firewall"></a> [create\_firewall](#input\_create\_firewall) | Create a DigitalOcean firewall in front of the droplet. Disable if you manage firewalls externally. | `bool` | `true` | no |
| <a name="input_docker_registries"></a> [docker\_registries](#input\_docker\_registries) | Private Docker registries rendered into [[docker.registries]] in runefile.toml. Three shapes: (1) from\_secret reference to an externally-managed Rune Secret — runed infers auth\_type from the secret's keys; (2) from\_secret + bootstrap = true + data = { ... } — runed creates/updates the secret on first start using env-expanded values supplied via var.runed\_environment; (3) inline username/password/token rendered as plaintext into the runefile (demo use only). In username, password, token and data, runed replaces $NAME and ${NAME} with environment variables: put a value that contains a $ into runed\_environment and refer to it by name. These values are part of the droplet's user data, which isn't secret: services on the droplet can read it. Use credentials that can only read the registry, or create the Rune Secret yourself and refer to it with from\_secret. | <pre>list(object({<br/>    name      = string<br/>    registry  = string<br/>    auth_type = optional(string, "basic")<br/>    username  = optional(string, "")<br/>    password  = optional(string, "")<br/>    token     = optional(string, "")<br/>    region    = optional(string, "")<br/><br/>    # fromSecret mode (RUNE-018). When from_secret is non-empty<br/>    # runed reads credentials from the named Rune Secret and<br/>    # infers auth_type from the secret's keys; the inline<br/>    # username/password/token/auth_type fields are ignored.<br/>    # Combine with bootstrap = true + a data map to have runed<br/>    # create-or-update the secret on first start (data values<br/>    # are env-expanded against /etc/rune/runed.env, see<br/>    # var.runed_environment).<br/>    from_secret           = optional(string, "")<br/>    from_secret_namespace = optional(string, "")<br/>    bootstrap             = optional(bool, false)<br/>    manage                = optional(string, "")<br/>    immutable             = optional(bool, false)<br/>    data                  = optional(map(string), {})<br/>  }))</pre> | `[]` | no |
| <a name="input_droplet_size"></a> [droplet\_size](#input\_droplet\_size) | DigitalOcean droplet size slug. Edge nodes terminating ACME-signed traffic should be at least s-1vcpu-2gb. | `string` | `"s-2vcpu-4gb"` | no |
| <a name="input_enable_backups"></a> [enable\_backups](#input\_enable\_backups) | Enable weekly droplet backups. | `bool` | `false` | no |
| <a name="input_enable_ipv6"></a> [enable\_ipv6](#input\_enable\_ipv6) | Enable IPv6 on the droplet. | `bool` | `true` | no |
| <a name="input_enable_monitoring"></a> [enable\_monitoring](#input\_enable\_monitoring) | Enable DigitalOcean monitoring agent. | `bool` | `true` | no |
| <a name="input_enable_tls"></a> [enable\_tls](#input\_enable\_tls) | Serve the gRPC API and the dashboard over TLS, with a self-signed certificate that runed creates on first boot. Without it, tokens cross the network unencrypted. Only affects new droplets (see rune\_version). | `bool` | `false` | no |
| <a name="input_environment"></a> [environment](#input\_environment) | Environment label used in the droplet name and tags (e.g. 'dev', 'prod'). | `string` | `"dev"` | no |
| <a name="input_extra_inbound_tcp_ports"></a> [extra\_inbound\_tcp\_ports](#input\_extra\_inbound\_tcp\_ports) | Additional TCP ports to open inbound (gated by api\_allowed\_cidrs). Useful while you stand up apps before they sit behind the edge ingress. | `list(number)` | `[]` | no |
| <a name="input_grpc_port"></a> [grpc\_port](#input\_grpc\_port) | Port for the rune gRPC API. | `number` | `7863` | no |
| <a name="input_http_port"></a> [http\_port](#input\_http\_port) | Port for the rune HTTP API. | `number` | `7861` | no |
| <a name="input_image"></a> [image](#input\_image) | Base image slug. Tested on Ubuntu 24.04 LTS; older Debian/Ubuntu releases may work but are unsupported. | `string` | `"ubuntu-24-04-x64"` | no |
| <a name="input_ingress_allowed_cidrs"></a> [ingress\_allowed\_cidrs](#input\_ingress\_allowed\_cidrs) | CIDR blocks allowed to reach :80 and :443 when node\_role = 'edge'. Public by default since edge nodes terminate user traffic. | `list(string)` | <pre>[<br/>  "0.0.0.0/0",<br/>  "::/0"<br/>]</pre> | no |
| <a name="input_log_format"></a> [log\_format](#input\_log\_format) | Log format (text or json). | `string` | `"text"` | no |
| <a name="input_log_level"></a> [log\_level](#input\_log\_level) | Log level (debug, info, warn, error). | `string` | `"info"` | no |
| <a name="input_metrics_addr"></a> [metrics\_addr](#input\_metrics\_addr) | Address for the Prometheus metrics endpoint. Default binds to loopback only; expose by setting to ':9100' AND opening the port via extra\_inbound\_tcp\_ports. | `string` | `"127.0.0.1:9100"` | no |
| <a name="input_name"></a> [name](#input\_name) | Droplet name. When empty, defaults to 'rune-<environment>'. Also used as the prefix for the firewall ('<name>-fw') and the default bootstrap CLI context name. | `string` | `""` | no |
| <a name="input_node_role"></a> [node\_role](#input\_node\_role) | Rune node role. 'edge' nodes bind :80/:443 and run the ACME orchestrator; 'worker' nodes only run services. | `string` | `"edge"` | no |
| <a name="input_project_id"></a> [project\_id](#input\_project\_id) | Optional DigitalOcean project ID to attach the droplet to. Empty disables attachment. | `string` | `""` | no |
| <a name="input_region"></a> [region](#input\_region) | DigitalOcean region slug. | `string` | `"lon1"` | no |
| <a name="input_rune_version"></a> [rune\_version](#input\_rune\_version) | Rune release to install on first boot, as a full tag, v0.0.1-dev.155 or newer. The installer comes from the same tag. The droplet ignores user\_data changes after creation (see lifecycle block in main.tf), so changing this affects new droplets only; see "Upgrade paths" in the README for an existing droplet. | `string` | `"v0.0.1-dev.155"` | no |
| <a name="input_runed_environment"></a> [runed\_environment](#input\_runed\_environment) | Environment variables exported to the runed process via /etc/rune/runed.env (referenced by the systemd unit's EnvironmentFile). Use for secrets consumed by runefile bootstrap blocks (e.g. GHCR\_PAT for a registry's bootstrap data map). Pass via TF\_VAR\_runed\_environment or a sensitive tfvars file; values are written to the droplet's filesystem with mode 0600. They are also part of the droplet's user data, which isn't secret: services on the droplet can read it. Use credentials with as few rights as possible. | `map(string)` | `{}` | no |
| <a name="input_ssh_allowed_cidrs"></a> [ssh\_allowed\_cidrs](#input\_ssh\_allowed\_cidrs) | CIDR blocks allowed to reach SSH (port 22). Tighten in production. | `list(string)` | <pre>[<br/>  "0.0.0.0/0",<br/>  "::/0"<br/>]</pre> | no |
| <a name="input_ssh_key_ids"></a> [ssh\_key\_ids](#input\_ssh\_key\_ids) | DigitalOcean SSH key IDs (or fingerprints) to install on the droplet. At least one is required so cloud-init / bootstrap can reach the host. | `list(string)` | n/a | yes |
| <a name="input_tags"></a> [tags](#input\_tags) | Extra droplet tags. The module always adds 'rune' and 'rune-<environment>'. | `list(string)` | `[]` | no |
## Outputs

| Name | Description |
|------|-------------|
| <a name="output_bootstrap_token_path"></a> [bootstrap\_token\_path](#output\_bootstrap\_token\_path) | Local path where the admin bootstrap token was written. Empty when bootstrap = false. |
| <a name="output_droplet_id"></a> [droplet\_id](#output\_droplet\_id) | DigitalOcean droplet ID. |
| <a name="output_droplet_name"></a> [droplet\_name](#output\_droplet\_name) | Droplet name (var.name when set, otherwise 'rune-<environment>'). |
| <a name="output_firewall_id"></a> [firewall\_id](#output\_firewall\_id) | Firewall ID (empty when create\_firewall = false). |
| <a name="output_grpc_endpoint"></a> [grpc\_endpoint](#output\_grpc\_endpoint) | Address to point the rune CLI `--server` flag at. |
| <a name="output_http_endpoint"></a> [http\_endpoint](#output\_http\_endpoint) | URL of the dashboard and the HTTP API. Without enable\_tls, runed serves them on the droplet's own 127.0.0.1 only: open an SSH tunnel first (see Dashboard in the README). |
| <a name="output_ipv4_address"></a> [ipv4\_address](#output\_ipv4\_address) | Public IPv4 address of the droplet. |
| <a name="output_ipv6_address"></a> [ipv6\_address](#output\_ipv6\_address) | Public IPv6 address of the droplet (empty if disabled). |
| <a name="output_rune_login_command"></a> [rune\_login\_command](#output\_rune\_login\_command) | Ready-to-paste `rune login` command. Empty when bootstrap = false. |
| <a name="output_tls_fingerprint"></a> [tls\_fingerprint](#output\_tls\_fingerprint) | Fingerprint of the server's certificate (sha256:<hex>), to compare with what `rune context trust` shows, or to set as caFingerprint in CI. Empty unless enable\_tls and bootstrap are both true, or if the file next to the token is gone. |
| <a name="output_urn"></a> [urn](#output\_urn) | Droplet URN, useful when wiring further DigitalOcean resources. |
<!-- END_TF_DOCS -->
