# The audit device is cluster-level, so vault-ent-local's bootstrap.sh owns it
# (file/), not this demo. `make audit` reads its path from Vault.

# ---------------------------------------------------------------------------
# 1. Tenancy: the CI integration lives in its own namespace, so its auth,
#    policies and secrets engine are delegated and isolated from other teams.
# ---------------------------------------------------------------------------
resource "vault_namespace" "ci" {
  path = var.namespace
}

# ---------------------------------------------------------------------------
# 2. The JFrog plugin. Registered once in the ROOT catalog, pinned to the
#    SHA-256 from JFrog's release checksums. Vault refuses to run a binary
#    whose hash differs, on any node.
# ---------------------------------------------------------------------------
resource "vault_plugin" "artifactory" {
  type    = "secret"
  name    = "artifactory"
  command = var.plugin_command
  version = var.plugin_version
  sha256  = var.plugin_sha256
}

# ...and mounted inside the team namespace, at an explicit plugin version, so
# an upgrade is a deliberate `vault secrets tune -plugin-version` + reload.
resource "vault_mount" "artifactory" {
  namespace      = vault_namespace.ci.path_fq
  path           = "artifactory"
  type           = vault_plugin.artifactory.name
  plugin_version = vault_plugin.artifactory.version
  description    = "JFrog Platform: short-lived, group-scoped access tokens"

  # Hard ceiling for anything this engine issues, whatever a role says.
  default_lease_ttl_seconds = 900  # 15m
  max_lease_ttl_seconds     = 3600 # 1h
}

# NOTE: artifactory/config/admin is NOT managed here. The admin token is a
# one-time handoff done by scripts/connect-jfrog.sh, which then rotates it so
# only Vault holds a valid copy. Keeping it out of Terraform also keeps it out
# of Terraform state.
