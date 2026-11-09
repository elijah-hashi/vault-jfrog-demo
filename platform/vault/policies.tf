# One policy per pipeline stage. Each can mint exactly one kind of Artifactory
# token, so a PR build can never ask for a publish token, whatever its YAML says.

resource "vault_policy" "ci_pull" {
  namespace = vault_namespace.ci.path_fq
  name      = "ci-pull"
  policy    = <<-EOT
    path "artifactory/token/ci-pull" {
      capabilities = ["read"]
    }
  EOT
}

resource "vault_policy" "ci_publish" {
  namespace = vault_namespace.ci.path_fq
  name      = "ci-publish"
  policy    = <<-EOT
    path "artifactory/token/ci-publish" {
      capabilities = ["read"]
    }
  EOT
}

resource "vault_policy" "release_promote" {
  namespace = vault_namespace.ci.path_fq
  name      = "release-promote"
  policy    = <<-EOT
    path "artifactory/token/release-promote" {
      capabilities = ["read"]
    }
  EOT
}
