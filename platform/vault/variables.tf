variable "namespace" {
  description = "Vault Enterprise namespace that owns the CI integration."
  type        = string
  default     = "ci-platform"
}

variable "github_repo" {
  description = "owner/name of the app repository whose workflows may log in."
  type        = string
}

variable "jwt_audience" {
  description = "Audience the workflow requests on its GitHub OIDC token; the JWT roles accept only this."
  type        = string
  default     = "vault.ci-platform"
}

# --- plugin (written by scripts/fetch-plugin.sh into plugin.auto.tfvars) ----
variable "plugin_version" {
  type = string
}

variable "plugin_sha256" {
  description = "SHA-256 from JFrog's release checksums file, not computed locally."
  type        = string
}

variable "plugin_command" {
  type    = string
  default = "artifactory-secrets-plugin"
}

variable "jfrog_connected" {
  description = "True once artifactory/config/admin exists. Set automatically by scripts/tf.sh."
  type        = bool
  default     = false
}

# --- Artifactory groups the Vault roles map onto (created in platform/jfrog) --
variable "jfrog_groups" {
  type = object({
    pull    = string
    publish = string
    promote = string
  })
  default = {
    pull    = "ci-readers"
    publish = "ci-publishers"
    promote = "release-managers"
  }
}
