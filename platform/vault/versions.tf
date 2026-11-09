terraform {
  required_version = ">= 1.9"
  required_providers {
    vault = {
      source  = "hashicorp/vault"
      version = "~> 5.13"
    }
  }
}

# VAULT_ADDR and VAULT_TOKEN come from the environment (Makefile). Every
# resource below that lives in the team namespace sets `namespace` explicitly.
provider "vault" {}
