# ---------------------------------------------------------------
# Optional bootstrap step.
#
# When var.bootstrap = true, this file:
#   1. Waits for the droplet's gRPC port to accept TCP connections
#      (proxy for "cloud-init finished + runed up").
#   2. SSHes in and runs `rune admin bootstrap` to mint a one-time
#      root admin token.
#   3. Pulls the token to the operator's machine via `scp`.
#   4. Emits a `rune login` command as an output for one-paste use.
#
# Implementation notes:
# - We use null_resource + local-exec rather than the `remote-exec`
#   provisioner so the operation is observable in plan/apply logs
#   and a failed one runs again on the next apply. After a successful
#   one, runed refuses another.
# - The trigger keys on droplet ID + token path so destroying and
#   recreating the droplet re-bootstraps automatically.
# - SSH StrictHostKeyChecking is disabled because the droplet's
#   host key is unknown until first boot. So the token and the TLS
#   fingerprint are only as trustworthy as this connection; the README
#   describes how to check the fingerprint independently.
# ---------------------------------------------------------------

locals {
  bootstrap_context = var.bootstrap_context_name != "" ? var.bootstrap_context_name : local.name

  # With TLS, the certificate has to be pinned before the first connection.
  # Single quotes only where the shell needs them, so that the command also
  # works as $(terraform output -raw rune_login_command).
  rune_login_args = [
    for a in [local.bootstrap_context, abspath(var.bootstrap_token_path), var.bootstrap_namespace] :
    can(regex("^[A-Za-z0-9_./:@%+=,-]+$", a)) ? a : "'${replace(a, "'", "'\\''")}'"
  ]

  rune_login_command = format(
    var.enable_tls ? "rune login %[1]s --server %[2]s:%[3]d --token-file %[4]s --default-namespace %[5]s --no-verify && rune context trust %[1]s" : "rune login %s --server %s:%d --token-file %s --default-namespace %s",
    local.rune_login_args[0],
    digitalocean_droplet.this.ipv4_address,
    var.grpc_port,
    local.rune_login_args[1],
    local.rune_login_args[2],
  )

  # The resource ID makes Terraform read the file after the bootstrap wrote it.
  tls_fingerprint_file = "${var.bootstrap_token_path}.tls-fingerprint"
  tls_fingerprint = try(
    trimspace(file(null_resource.bootstrap[0].id != "" ? local.tls_fingerprint_file : "")), ""
  )
}

resource "null_resource" "bootstrap" {
  count = var.bootstrap ? 1 : 0

  triggers = {
    droplet_id = digitalocean_droplet.this.id
    token_path = var.bootstrap_token_path
  }

  lifecycle {
    precondition {
      condition     = var.bootstrap_ssh_private_key != ""
      error_message = "bootstrap = true requires bootstrap_ssh_private_key to be set."
    }
  }

  # Wait for SSH + runed gRPC port to be reachable, then bootstrap
  # and pull the token. Embedded in a single shell so a partial
  # failure leaves the resource tainted for re-apply.
  provisioner "local-exec" {
    interpreter = ["/bin/bash", "-eu", "-o", "pipefail", "-c"]
    environment = {
      DROPLET_IP       = digitalocean_droplet.this.ipv4_address
      SSH_USER         = var.bootstrap_ssh_user
      SSH_KEY_CONTENT  = var.bootstrap_ssh_private_key
      GRPC_PORT        = tostring(var.grpc_port)
      TOKEN_LOCAL_PATH = var.bootstrap_token_path
      WAIT_TIMEOUT     = var.bootstrap_wait_timeout
      FINGERPRINT_PATH = var.enable_tls ? local.tls_fingerprint_file : ""
    }
    command = <<-BOOTSTRAP
      tmpkey=$(mktemp)
      trap 'rm -f "$tmpkey"' EXIT
      printf '%s\n' "$SSH_KEY_CONTENT" > "$tmpkey"
      chmod 600 "$tmpkey"

      ssh_opts=(
        -i "$tmpkey"
        -o StrictHostKeyChecking=no
        -o UserKnownHostsFile=/dev/null
        -o LogLevel=ERROR
        -o ConnectTimeout=10
      )

      # 1) wait until SSH responds
      deadline=$(( $(date +%s) + $(echo "$WAIT_TIMEOUT" | sed -E 's/m$/*60/;s/s$//' | bc) ))
      while ! ssh "$${ssh_opts[@]}" "$SSH_USER@$DROPLET_IP" 'true' 2>/dev/null; do
        if [ "$(date +%s)" -ge "$deadline" ]; then
          echo "timed out waiting for SSH on $DROPLET_IP" >&2
          exit 1
        fi
        sleep 5
      done

      # 2) wait for runed gRPC port via remote nc (cloud-init may
      #    still be installing when SSH first answers)
      while ! ssh "$${ssh_opts[@]}" "$SSH_USER@$DROPLET_IP" "</dev/tcp/127.0.0.1/$GRPC_PORT" 2>/dev/null; do
        if [ "$(date +%s)" -ge "$deadline" ]; then
          echo "timed out waiting for runed gRPC on :$GRPC_PORT" >&2
          exit 1
        fi
        sleep 5
      done

      # With TLS, read the certificate's fingerprint. Over SSH, not over the
      # connection it is meant to check. Retried, as cloud-init may be
      # restarting runed at this moment.
      if [ -n "$FINGERPRINT_PATH" ]; then
        read_fingerprint="openssl s_client -connect 127.0.0.1:$GRPC_PORT </dev/null 2>/dev/null |
          openssl x509 -pubkey -noout 2>/dev/null | openssl pkey -pubin -outform der 2>/dev/null | sha256sum"
        fingerprint=""
        empty=e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855 # sha256 of nothing
        while [ -z "$fingerprint" ] || [ "$fingerprint" = "$empty" ]; do
          if [ "$(date +%s)" -ge "$deadline" ]; then
            echo "timed out waiting for runed to serve TLS on :$GRPC_PORT" >&2
            exit 1
          fi
          fingerprint=$(ssh "$${ssh_opts[@]}" "$SSH_USER@$DROPLET_IP" "$read_fingerprint" | cut -d' ' -f1) || fingerprint=""
          sleep 2
        done
        mkdir -p "$(dirname "$FINGERPRINT_PATH")"
        echo "sha256:$fingerprint" > "$FINGERPRINT_PATH"
      fi

      # The CLI on the droplet connects to grpc_port, and with TLS it has to
      # trust the certificate too. Nothing in this file is secret.
      ssh "$${ssh_opts[@]}" "$SSH_USER@$DROPLET_IP" 'cat > /tmp/rune-cli.yaml' <<< \
        "{current-context: local, contexts: {local: {server: 'localhost:$GRPC_PORT'$${FINGERPRINT_PATH:+, caFingerprint: 'sha256:$fingerprint'}}}}"

      # 3) bootstrap. runed creates the first token only once.
      if ! ssh "$${ssh_opts[@]}" "$SSH_USER@$DROPLET_IP" \
        "rune admin bootstrap --out-file /tmp/rune-admin.token --config /tmp/rune-cli.yaml"; then
        echo "The bootstrap failed. If the cluster is already bootstrapped, the token exists: look for it" >&2
        echo "at $TOKEN_LOCAL_PATH here, or at /tmp/rune-admin.token on the droplet." >&2
        echo "Keep it, and stop Terraform from trying again (rune is the name of your module block):" >&2
        echo "  terraform untaint 'module.rune.null_resource.bootstrap[0]'" >&2
        exit 1
      fi

      # 4) copy token down + lock it down
      mkdir -p "$(dirname "$TOKEN_LOCAL_PATH")"
      scp "$${ssh_opts[@]}" "$SSH_USER@$DROPLET_IP:/tmp/rune-admin.token" "$TOKEN_LOCAL_PATH"
      chmod 600 "$TOKEN_LOCAL_PATH"

      # 5) wipe the remote copy
      ssh "$${ssh_opts[@]}" "$SSH_USER@$DROPLET_IP" 'shred -u /tmp/rune-admin.token || rm -f /tmp/rune-admin.token'

      echo "bootstrap complete: $TOKEN_LOCAL_PATH"
    BOOTSTRAP
  }

  depends_on = [digitalocean_droplet.this, digitalocean_firewall.this]
}
