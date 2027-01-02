# Changelog

All notable changes to this module are documented here. Format
follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/);
versioning follows [SemVer](https://semver.org/).

This module is pre-1.0 and tracks Rune's own pre-1.0 development.
Breaking changes can land on any minor bump (`0.x.0`) until
`v1.0.0`. Patch bumps (`0.x.y`) stay backwards-compatible.

## [Unreleased]

## [0.1.0] - 2027-01-02

A minor version, because it breaks configurations that pin an older
`rune_version`. So a constraint such as `~> 0.0.9` doesn't pick it up,
nor this security fix: use `~> 0.1.0`.

### Security
- New droplets get v0.0.1-dev.155 by default, instead of v0.0.1-dev.44, and
  `rune_version` now has to be v0.0.1-dev.155 or newer. In older releases, a
  service's secret or configmap mount could write files outside its directory
  (GHSA-gx7f-hvxj-966q), snapshots of local volumes could read data from outside
  the volume (GHSA-gj8v-9w99-hx4v), or the server's memory could be used up over
  the network (GHSA-vp52-pcj8-j9qc, in gRPC).
- The installer comes from the tag in `rune_version`, not from rune's
  `master` branch, which holds an installer from November 2025. So
  `rune_version` has to be a full release tag such as `v0.0.1-dev.155`.

### Changed
- runed now runs as the `rune` user, from the unit the installer writes,
  as on any other Rune server. The runefile stays at
  `/etc/rune/runefile.toml`, and `runed_environment` is still read from
  `/etc/rune/runed.env`, now through a drop-in.
- The bootstrap step connects to `grpc_port` also without TLS.
- runed gets the `disk` group through that drop-in, so that it can format
  and mount block volumes as the `rune` user.

**Breaking:** a configuration that sets `rune_version` to an older
release, or to a branch, no longer plans, also when its droplet exists
already. Set it to v0.0.1-dev.155 or newer. That doesn't touch an
existing droplet: it ignores user data changes, so with the default
`rune_version` a plan after updating the module shows nothing new for
it. The README's upgrade table says how to upgrade one.

### Added
- New `enable_tls` variable: serves the gRPC API and the dashboard over
  TLS, with a self-signed certificate. Off by default, so existing
  configs are unaffected.
- New `tls_fingerprint` output, filled in when `bootstrap` is on too. With
  both, `rune_login_command` also pins the certificate.

### Fixed
- Quotes, backslashes and line breaks in `docker_registries`, for example in a
  password, no longer give a runefile that runed can't read.
  Remove escapes you added for this, and quotes around the keys of `data`: the module
  adds them itself now.
- `runed_environment` values reach runed unchanged. systemd used to drop
  backslashes and surrounding quotes. Remove quotes you added for systemd:
  they are now part of the value. Line breaks are refused.
- `http_endpoint` names an address that answers. Without `enable_tls`, runed
  serves the dashboard and the HTTP API on `127.0.0.1` only, so the output is
  now `http://127.0.0.1:<http_port>`, for use through an SSH tunnel.
- The README no longer says that `-replace` of the bootstrap step makes a new
  admin token. runed refuses a second bootstrap, so that apply failed. It now
  shows how to replace the token with the `rune` CLI.
- `grpc_port`, `http_port` and `extra_inbound_tcp_ports` must be whole numbers from
  1 to 65535. `0` opened every TCP port.
- When the bootstrap step fails, it says where to look for the token and how to stop
  Terraform from repeating the step.
- A changed `ssh_key_ids` or `image` no longer replaces the droplet, which deleted
  all data on it. It only affects new droplets.

## [0.0.9] - 2026-05-15

### Added
- New `name` variable to override the droplet name. When unset, the
  module keeps the previous `rune-<environment>` default, so existing
  configs are unaffected. The custom name also flows into the
  firewall name (`<name>-fw`) and the bootstrap CLI context fallback.

## [0.0.8] - 2026-05-14

### Changed
- Systemd unit no longer passes `--config /etc/rune/runefile.toml`.
  runed v0.0.1-dev.50+ auto-discovers `/etc/rune/runefile.toml` on
  startup, and dropping the flag means a redeployed unit picks up
  the canonical path without per-host overrides. **Requires runed
  v0.0.1-dev.50 or newer**; earlier versions stamped a stub
  `runefile.yaml` into the data dir whenever `--config` was unset.

## [0.0.7] - 2026-05-13

### Fixed
- Republish v0.0.6 under a fresh version. The Terraform Registry
  indexed `v0.0.6` against an orphan commit SHA (a tag pushed before
  a `git rebase` on `main` that left the originally-tagged commit
  unreachable, then retagged). Downstream `terraform init -upgrade`
  with `version = "0.0.6"` fails with `fatal: reference is not a
  tree: <sha>` because the Registry's `x-terraform-get` redirect
  points at a SHA that doesn't exist in the GitHub repo. Registry
  tag→SHA mappings cache for 7 days (`max-age=604800`), so a resync
  of `v0.0.6` would not propagate reliably to downstream clients.
  v0.0.7 is byte-identical to v0.0.6's intended content; consumers
  on `v0.0.6` should bump to `v0.0.7`.

## [0.0.6] - 2026-05-13

### Added
- `lifecycle { ignore_changes = [user_data] }` on the droplet. Cloud-init
  is at-most-once so a changed `user_data` never re-runs on an existing
  host, but Terraform's default behaviour on `user_data` drift was to
  mark the droplet for **replacement** (destroy + create) — which would
  wipe `/var/lib/rune` (KEK, BadgerDB store) and any host-local volumes.
  Operators bumping `var.rune_version` to upgrade now get a no-op plan
  on existing droplets; new droplets created from scratch still pick
  up the rendered template. To deliberately force a fresh droplet at a
  new version, use `terraform apply -replace=...`. See the new "Upgrade
  paths" table in the README.

### Changed
- Bump default `rune_version` to `v0.0.1-dev.44`. Picks up the full
  RUNE-121 init-step chain end-to-end (initSteps wire plumbing, init
  step entrypoint semantics, inherited and case-insensitive
  securityContext, main-container command/args propagation), plus
  `scripts/upgrade-server.sh` which is now the canonical in-place
  upgrade path — see the [Upgrades guide on
  docs.runestack.io](https://docs.runestack.io/operations/upgrades/).
- `var.rune_version` description now spells out its semantics under
  `ignore_changes`: it sets the version a fresh droplet starts on, not
  the version of an existing droplet. In-place upgrades happen
  out-of-band via `upgrade-server.sh`.

## [0.0.5] - 2026-05-11

### Added
- Bump default `rune_version` to `v0.0.1-dev.35` (RUNE-111/112/113 +
  RUNE-105 cast-templating + Config schema completion). The
  rendered runefile is now lint-clean against `rune lint
  /etc/rune/runefile.toml`, including `docker.registries[*].auth`
  with `fromSecret` / `bootstrap` / `manage` / `data`.
- `var.docker_registries[*]` gained `from_secret`,
  `from_secret_namespace`, `bootstrap`, `manage`, `immutable`,
  and `data` fields. Setting `from_secret` makes the rendered
  runefile reference an encrypted Rune Secret instead of
  embedding plaintext credentials. Combined with
  `bootstrap = true` + a `data = { ... }` map, runed creates or
  updates the Secret on first start using env-expanded values
  (RUNE-018 secret-bootstrap mode), so PATs and tokens never
  land in the runefile or in Terraform state as cleartext config.
  Once a fromSecret is set, runed infers the auth type from the
  secret's data keys (username+password → basic, token → bearer,
  .dockerconfigjson → docker config JSON, awsAccessKeyId+… →
  ECR), so omit `auth_type` and inline credentials in that mode.
- `var.runed_environment` (sensitive map) — written to
  `/etc/rune/runed.env` (mode 0600) and consumed by the `runed`
  systemd unit via `EnvironmentFile=`. Used to supply env-backed
  values for `bootstrap` registry data (e.g. `GHCR_PAT`) and any
  other `${ENV}` references inside the runefile.
- Two new plan-time validations on `docker_registries`:
  inline `username`/`password`/`token` may not coexist with
  `from_secret` (would be silently ignored by runed); and
  `data = { ... }` requires `bootstrap = true` (data is the
  bootstrap seed and is ignored at runtime).

### Changed
- `runed.service` written by cloud-init now declares
  `EnvironmentFile=-/etc/rune/runed.env` (the leading `-` makes it
  optional, so existing applies without `runed_environment` keep
  working). The runefile is also `chmod 600` after rendering.
- `runefile.toml.tftpl` no longer renders `auth.type` when
  `from_secret` is set — runed will overwrite it from the
  secret's keys anyway, so emitting it was misleading.
- `examples/with-bootstrap` demonstrates GHCR credentials stored
  as a Rune Secret via the new `from_secret` + `bootstrap` flow.

## [0.0.4] - 2026-05-10

### Added
- `var.docker_registries` — list of registry credentials rendered
  into `[[docker.registries]]` blocks in `runefile.toml`. Supports
  `auth_type = "basic"` (username + password / GHCR PAT),
  `"token"` (long-lived bearer), and `"ecr"` (AWS region; runed
  mints short-lived tokens at pull time). Closes the gap that
  forced operators to SSH in and run `rune admin registry add`
  after every apply, or to ship credentials out-of-band.

### Changed
- `var.rune_version` default bumped from `v0.0.1-dev.22` to
  `v0.0.1-dev.32`. Pulls in: per-RPC CLI deadlines (no more
  hung `rune whoami`), gRPC + OTel security bumps, the
  ListInstances filter fix (so `rune get service <name>` shows
  instances again), the install-server.sh runefile-placement
  fix (canonical `/etc/rune/runefile.toml` + explicit `--config`
  flag), and CreateToken policy validation (so `--policy <typo>`
  fails fast instead of silently issuing a useless token).

## [0.0.3] - 2026-05-09

### Changed
- `local.rune_login_command` (output `rune_login_command`) now emits
  `--default-namespace` instead of `--namespace`. The `--namespace`
  flag on `rune login` was overloaded with the per-operation
  `--namespace` flag used everywhere else in the CLI; the new flag
  name reflects that this value is *stored* in the saved context as
  the default for future commands, not the target of the login.

### Compatibility
- Requires Rune CLI ≥ `v0.0.1-dev.23` on the operator's machine
  (the version that introduces `--default-namespace`). Older CLIs
  will reject the unknown flag. The deprecated `--namespace` alias
  remains accepted by the new CLI for one release; if you must
  support an older operator CLI, pin this module to `0.0.2`.

## [0.0.2] - 2026-05-09

### Changed
- `examples/with-bootstrap` now takes the SSH private key as PEM
  contents (`var.ssh_private_key`) instead of reading from a path
  with `file()`. The previous default (`~/.ssh/id_ed25519`) failed
  static lint runs (tflint, `terraform validate` in CI) because
  `file()` is evaluated at configuration time and the path doesn't
  exist in CI runners. Pass via
  `TF_VAR_ssh_private_key="$(cat ~/.ssh/id_ed25519)"`.

## [0.0.1] - 2026-05-09

### Added
- Initial public release.
- Single-droplet provisioning on DigitalOcean (droplet, firewall,
  optional project attachment).
- Cloud-init installs `runed` via the upstream installer pinned to
  `var.rune_version` (default `v0.0.1-dev.22`).
- `node_role` toggle between `edge` (binds :80/:443, runs ACME) and
  `worker`.
- Optional `bootstrap = true` flow: SSHes in, runs
  `rune admin bootstrap`, copies the token to disk, outputs the
  ready-to-paste `rune login` command.
- Examples: `minimal`, `edge-with-tls`, `with-bootstrap`.

[Unreleased]: https://github.com/runestack/terraform-digitalocean-rune/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/runestack/terraform-digitalocean-rune/releases/tag/v0.1.0
[0.0.9]: https://github.com/runestack/terraform-digitalocean-rune/releases/tag/v0.0.9
[0.0.8]: https://github.com/runestack/terraform-digitalocean-rune/releases/tag/v0.0.8
[0.0.7]: https://github.com/runestack/terraform-digitalocean-rune/releases/tag/v0.0.7
[0.0.6]: https://github.com/runestack/terraform-digitalocean-rune/releases/tag/v0.0.6
[0.0.5]: https://github.com/runestack/terraform-digitalocean-rune/releases/tag/v0.0.5
[0.0.4]: https://github.com/runestack/terraform-digitalocean-rune/releases/tag/v0.0.4
[0.0.3]: https://github.com/runestack/terraform-digitalocean-rune/releases/tag/v0.0.3
[0.0.2]: https://github.com/runestack/terraform-digitalocean-rune/releases/tag/v0.0.2
[0.0.1]: https://github.com/runestack/terraform-digitalocean-rune/releases/tag/v0.0.1
