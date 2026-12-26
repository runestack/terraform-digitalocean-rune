# Edge node with automated bootstrap

```bash
export TF_VAR_do_token="dop_v1_..."
export TF_VAR_ssh_key_name="my-laptop"
export TF_VAR_acme_email="ops@example.com"
export TF_VAR_ssh_private_key="$(cat ~/.ssh/id_ed25519)"

# Optional: also store GHCR credentials as an encrypted Rune Secret.
export TF_VAR_ghcr_username="my-github-user"
# Use a token that can do nothing but read packages (scope read:packages).
export TF_VAR_ghcr_pat="<read-only-token>"

terraform init
terraform apply
```

`ssh_private_key` is the PEM contents themselves — passed in
directly so the example stays evaluable by `tflint` and other
static checkers (which can't read files outside the config).

When apply finishes:

```bash
$(terraform output -raw rune_login_command)
rune whoami
```

The admin token sits at the path printed by
`terraform output -raw bootstrap_token_path` (mode 0600). Treat it
like a root password.

## Registry credentials as Rune Secrets

When `ghcr_username` + `ghcr_pat` are set, the rendered runefile
carries only a `fromSecret = "ghcr-credentials"` reference. On
first start, runed reads `GHCR_USERNAME` and `GHCR_PAT` from
`/etc/rune/runed.env` (written by cloud-init from
`var.runed_environment`), creates the `ghcr-credentials` Secret
in the `system` namespace, encrypts it under the per-secret DEK,
and uses it for image pulls. No PAT is ever written to the
runefile itself.

`runed` infers the auth type from the secret's data keys (see
`resolveRegistrySecret`): `username + password` → basic,
`token` → bearer, `.dockerconfigjson` → docker config JSON,
`awsAccessKeyId + …` → ECR. So once the secret exists, the
`auth.data` block in the runefile is irrelevant — the secret
contents are the source of truth.

To verify after login:

```bash
rune get secret ghcr-credentials -n system
```

The credentials reach the droplet in its user data, which isn't secret:
services on the droplet can read it. So use a token that can only read packages,
not your own login. To keep it out of user data altogether, create the secret
yourself after the first login, and set only `from_secret` in
`docker_registries`:

```bash
rune create secret ghcr-credentials -n system \
  --from-literal=username=my-github-user --from-literal=password=<read-only-token>
```

Then run `systemctl restart runed` on the droplet: it looks the secret up when it starts.

To rotate the token, change `GHCR_PAT` in `/etc/rune/runed.env` on the
droplet and run `systemctl restart runed`. A new `TF_VAR_ghcr_pat` alone only
affects new droplets, because the module ignores changed user data.

## Replace the admin token

Don't use `-replace` on the bootstrap step for this: a droplet bootstraps only
once, so the apply would fail. See
[Replace the admin token](../../README.md#replace-the-admin-token).
