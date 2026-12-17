# enable_tls must refuse every version that could serve plaintext instead.

# Planning new resources calls no API, so a made-up token is enough.
provider "digitalocean" {
  token = "unused"
}

variables {
  ssh_key_ids = ["1"]
  enable_tls  = true
}

run "refuses_empty" {
  command = plan
  variables {
    rune_version = ""
  }
  expect_failures = [digitalocean_droplet.this]
}

run "refuses_latest" {
  command = plan
  variables {
    rune_version = "latest"
  }
  expect_failures = [digitalocean_droplet.this]
}

run "refuses_edge" {
  command = plan
  variables {
    rune_version = "edge"
  }
  expect_failures = [digitalocean_droplet.this]
}

run "refuses_0_0_1_dev_44" {
  command = plan
  variables {
    rune_version = "0.0.1-dev.44"
  }
  expect_failures = [digitalocean_droplet.this]
}

run "refuses_v0_0_1_dev_44_arm" {
  command = plan
  variables {
    rune_version = "v0.0.1-dev.44-arm"
  }
  expect_failures = [digitalocean_droplet.this]
}

run "refuses_v0_0_1_dev_44" {
  command = plan
  variables {
    rune_version = "v0.0.1-dev.44"
  }
  expect_failures = [digitalocean_droplet.this]
}

run "refuses_v0_0_1_dev_149" {
  command = plan
  variables {
    rune_version = "v0.0.1-dev.149"
  }
  expect_failures = [digitalocean_droplet.this]
}

run "refuses_v0_0_0" {
  command = plan
  variables {
    rune_version = "v0.0.0"
  }
  expect_failures = [digitalocean_droplet.this]
}

run "refuses_v0_0_1_dev_152_arm" {
  command = plan
  variables {
    rune_version = "v0.0.1-dev.152-arm"
  }
  expect_failures = [digitalocean_droplet.this]
}

run "accepts_v0_0_1_dev_150" {
  command = plan
  variables {
    rune_version = "v0.0.1-dev.150"
  }
  assert {
    condition     = strcontains(local.runefile, "[server.tls]")
    error_message = "The runefile doesn't turn TLS on."
  }
}

run "accepts_v0_0_1_dev_152" {
  command = plan
  variables {
    rune_version = "v0.0.1-dev.152"
  }
  assert {
    condition     = strcontains(local.runefile, "[server.tls]")
    error_message = "The runefile doesn't turn TLS on."
  }
}

run "accepts_v0_0_1" {
  command = plan
  variables {
    rune_version = "v0.0.1"
  }
  assert {
    condition     = strcontains(local.runefile, "[server.tls]")
    error_message = "The runefile doesn't turn TLS on."
  }
}

run "accepts_v0_1_0" {
  command = plan
  variables {
    rune_version = "v0.1.0"
  }
  assert {
    condition     = strcontains(local.runefile, "[server.tls]")
    error_message = "The runefile doesn't turn TLS on."
  }
}

run "accepts_v0_1_0_rc_1" {
  command = plan
  variables {
    rune_version = "v0.1.0-rc.1"
  }
  assert {
    condition     = strcontains(local.runefile, "[server.tls]")
    error_message = "The runefile doesn't turn TLS on."
  }
}

run "accepts_v1_0_0" {
  command = plan
  variables {
    rune_version = "v1.0.0"
  }
  assert {
    condition     = strcontains(local.runefile, "[server.tls]")
    error_message = "The runefile doesn't turn TLS on."
  }
}

run "accepts_any_version_without_tls" {
  command = plan
  variables {
    enable_tls   = false
    rune_version = "latest"
  }
  assert {
    condition     = !strcontains(local.runefile, "[server.tls]")
    error_message = "The runefile turns TLS on without enable_tls."
  }
}
