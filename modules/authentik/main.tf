terraform {
  # required for "enabled" blocks
  required_version = ">= 1.11.0"
  required_providers {
    authentik = {
      source  = "goauthentik/authentik"
      version = ">= 2026.8.2"
    }
  }
}
