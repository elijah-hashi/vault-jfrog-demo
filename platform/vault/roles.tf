# ---------------------------------------------------------------------------
# Secrets-engine roles: each one maps to ONE Artifactory group. Vault never
# grants permissions in Artifactory itself; the group's permission targets
# (platform/jfrog) decide what a token can do. Vault decides WHO gets a token
# for that group, for how long, and keeps the lease to revoke it.
# ---------------------------------------------------------------------------
locals {
  artifactory_roles = {
    # PR builds: pull base images through the Docker Hub remote. Nothing else.
    ci-pull = {
      scope       = "applied-permissions/groups:${var.jfrog_groups.pull}"
      default_ttl = 600  # 10m
      max_ttl     = 1800 # 30m
    }
    # main builds: pull, plus push and tag images in the dev repository.
    ci-publish = {
      scope       = "applied-permissions/groups:${var.jfrog_groups.publish}"
      default_ttl = 600
      max_ttl     = 1800
    }
    # Manual promotion: copy a tested image from dev to prod.
    release-promote = {
      scope       = "applied-permissions/groups:${var.jfrog_groups.promote}"
      default_ttl = 300 # 5m
      max_ttl     = 900
    }
  }
}

resource "vault_generic_endpoint" "artifactory_role" {
  # The plugin refuses role writes ("backend not configured") until config/admin
  # exists, so roles land on the apply after `make connect`.
  for_each = { for name, role in local.artifactory_roles : name => role if var.jfrog_connected }

  namespace            = vault_namespace.ci.path_fq
  path                 = "${vault_mount.artifactory.path}/roles/${each.key}"
  ignore_absent_fields = true
  data_json = jsonencode({
    scope       = each.value.scope
    default_ttl = each.value.default_ttl
    max_ttl     = each.value.max_ttl
  })
}
