output "droplet_id" {
  description = "DigitalOcean droplet ID."
  value       = digitalocean_droplet.this.id
}

output "droplet_name" {
  description = "Droplet name (var.name when set, otherwise 'rune-<environment>')."
  value       = digitalocean_droplet.this.name
}

output "ipv4_address" {
  description = "Public IPv4 address of the droplet."
  value       = digitalocean_droplet.this.ipv4_address
}

output "ipv6_address" {
  description = "Public IPv6 address of the droplet (empty if disabled)."
  value       = digitalocean_droplet.this.ipv6_address
}

output "urn" {
  description = "Droplet URN, useful when wiring further DigitalOcean resources."
  value       = digitalocean_droplet.this.urn
}

output "grpc_endpoint" {
  description = "Address to point the rune CLI `--server` flag at."
  value       = "${digitalocean_droplet.this.ipv4_address}:${var.grpc_port}"
}

output "http_endpoint" {
  description = "URL of the dashboard and the HTTP API. Without enable_tls, runed serves them on the droplet's own 127.0.0.1 only: open an SSH tunnel first (see Dashboard in the README)."
  value       = var.enable_tls ? "https://${digitalocean_droplet.this.ipv4_address}:${var.http_port}" : "http://127.0.0.1:${var.http_port}"
}

output "firewall_id" {
  description = "Firewall ID (empty when create_firewall = false)."
  value       = var.create_firewall ? digitalocean_firewall.this[0].id : ""
}

# --- Bootstrap outputs (empty when bootstrap = false) ---

output "bootstrap_token_path" {
  description = "Local path where the admin bootstrap token was written. Empty when bootstrap = false."
  value       = var.bootstrap ? abspath(var.bootstrap_token_path) : ""
}

output "rune_login_command" {
  description = "Ready-to-paste `rune login` command. Empty when bootstrap = false."
  value       = var.bootstrap ? local.rune_login_command : ""
}

output "tls_fingerprint" {
  description = "Fingerprint of the server's certificate (sha256:<hex>), to compare with what `rune context trust` shows, or to set as caFingerprint in CI. Empty unless enable_tls and bootstrap are both true, or if the file next to the token is gone."
  value       = var.enable_tls && var.bootstrap ? local.tls_fingerprint : ""
}
