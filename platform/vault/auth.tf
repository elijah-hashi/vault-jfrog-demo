# ---------------------------------------------------------------------------
# Pipeline identity: GitHub Actions OIDC. No secret is stored in GitHub; each
# job presents a JWT that GitHub signs, and Vault checks WHO the job is
# (repository, branch, workflow, event) before issuing anything.
# ---------------------------------------------------------------------------
resource "vault_jwt_auth_backend" "github" {
  namespace          = vault_namespace.ci.path_fq
  path               = "github-actions"
  type               = "jwt"
  description        = "GitHub Actions OIDC"
  oidc_discovery_url = "https://token.actions.githubusercontent.com"
  bound_issuer       = "https://token.actions.githubusercontent.com"
}

locals {
  # Identity = the repository, asserted by GitHub. One Vault entity per repo,
  # so the repo can be audited, scoped and cut off on its own. The person and
  # run that triggered it are recorded as alias metadata in every audit entry.
  claim_mappings = {
    actor       = "actor"
    ref         = "ref"
    workflow    = "workflow"
    run_id      = "run_id"
    sha         = "sha"
    event_name  = "event_name"
    environment = "environment"
  }

  workflow_prefix = "${var.github_repo}/.github/workflows"

  jwt_roles = {
    # Any PR build in the repo: read-only registry access.
    pr-build = {
      policies = [vault_policy.ci_pull.name]
      bound_claims = {
        repository = var.github_repo
        event_name = "pull_request"
      }
    }
    # Pushes to main, from the reviewed build workflow only.
    main-build = {
      policies = [vault_policy.ci_publish.name]
      bound_claims = {
        repository   = var.github_repo
        event_name   = "push"
        ref          = "refs/heads/main"
        workflow_ref = "${local.workflow_prefix}/build.yml@refs/heads/main"
      }
    }
    # Manual promotion, from the promote workflow on main only.
    release = {
      policies = [vault_policy.release_promote.name]
      bound_claims = {
        repository   = var.github_repo
        event_name   = "workflow_dispatch"
        ref          = "refs/heads/main"
        workflow_ref = "${local.workflow_prefix}/promote.yml@refs/heads/main"
      }
    }
  }
}

resource "vault_jwt_auth_backend_role" "github" {
  for_each = local.jwt_roles

  namespace       = vault_namespace.ci.path_fq
  backend         = vault_jwt_auth_backend.github.path
  role_name       = each.key
  role_type       = "jwt"
  user_claim      = "repository"
  bound_audiences = [var.jwt_audience]
  bound_claims    = each.value.bound_claims
  claim_mappings  = local.claim_mappings
  token_policies  = each.value.policies

  # Short-lived, and NOT renewable past the job: a token lifted from a runner
  # is dead within 15 minutes, and revoking it revokes its Artifactory tokens.
  token_ttl     = 600       # 10m
  token_max_ttl = 900       # 15m
  token_type    = "service" # batch tokens cannot own leases; we need revocation
}
