terraform {
  required_version = ">= 1.9"
  required_providers {
    artifactory = {
      source  = "jfrog/artifactory"
      version = "~> 12.11"
    }
    platform = {
      source  = "jfrog/platform"
      version = "~> 2.2"
    }
    project = {
      source  = "jfrog/project"
      version = "~> 1.9"
    }
  }
}

# Both read JFROG_ACCESS_TOKEN from the environment (the operator's token,
# fetched from the Keychain by the Makefile). It is NOT the token Vault uses.
provider "artifactory" {
  url = "${var.jfrog_url}/artifactory"
}

provider "platform" {
  url = var.jfrog_url
}

provider "project" {
  url = var.jfrog_url
}
