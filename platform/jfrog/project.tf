# ---------------------------------------------------------------------------
# A JFrog Project gives the demo one scoped view of its three repositories.
# Repositories are assigned after creation, so their keys (and with them the
# workflows, the Vault roles and every image path) do not change.
# ---------------------------------------------------------------------------
resource "project_project" "demo" {
  key                      = var.project_key
  display_name             = "CI Demo"
  description              = "Images built by CI, issued credentials by Vault"
  max_storage_in_gibibytes = 10

  admin_privileges {
    manage_members   = true
    manage_resources = true
    index_resources  = true
  }
}

resource "project_repository" "assigned" {
  for_each = {
    base = artifactory_remote_docker_repository.dockerhub.key
    dev  = artifactory_local_docker_v2_repository.dev.key
    prod = artifactory_local_docker_v2_repository.prod.key
  }

  project_key = project_project.demo.key
  key         = each.value
}
