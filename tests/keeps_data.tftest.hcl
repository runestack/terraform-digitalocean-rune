# ignore_changes keeps Terraform from replacing a droplet, and with it all data on
# it, when the version, the SSH key or the image changes.
#
# A mocked provider never plans a replacement, so these compare the values that
# would cause one. A comparison of the droplet's id would always pass.

mock_provider "digitalocean" {
  # Made-up ids are letters, and the firewall takes only numbers.
  mock_resource "digitalocean_droplet" {
    defaults = { id = "1" }
  }
}

variables {
  ssh_key_ids = ["1"]
}

run "first_apply" {
}

run "a_new_version_key_and_image_keep_the_droplet" {
  command = plan
  variables {
    rune_version = "v0.0.1-dev.154"
    ssh_key_ids  = ["2"]
    image        = "image-2"
  }
  assert {
    condition     = strcontains(local.user_data, "v0.0.1-dev.154")
    error_message = "The new version isn't in the new user data, so this test shows nothing."
  }
  assert {
    condition     = strcontains(digitalocean_droplet.this.user_data, "v0.0.1-dev.153") && !strcontains(digitalocean_droplet.this.user_data, "v0.0.1-dev.154")
    error_message = "New user data would replace the droplet."
  }
  assert {
    condition     = join(",", digitalocean_droplet.this.ssh_keys) == "1"
    error_message = "A new SSH key would replace the droplet."
  }
  assert {
    condition     = digitalocean_droplet.this.image == "ubuntu-24-04-x64"
    error_message = "A new image would replace the droplet."
  }
}
