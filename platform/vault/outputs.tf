output "namespace" {
  value = vault_namespace.ci.path_fq
}

output "jwt_auth_path" {
  value = vault_jwt_auth_backend.github.path
}

output "jwt_audience" {
  value = var.jwt_audience
}

output "artifactory_roles" {
  value = keys(local.artifactory_roles)
}
