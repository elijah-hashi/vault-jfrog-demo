# ---------------------------------------------------------------------------
# Repositories: a Docker Hub pull-through cache, and dev -> prod locals.
# Images are built FROM the cache (so CI never talks to Docker Hub directly),
# pushed to dev on main, and promoted to prod by a separate, manual workflow.
# ---------------------------------------------------------------------------
resource "artifactory_remote_docker_repository" "dockerhub" {
  key                         = "dockerhub-remote"
  url                         = "https://registry-1.docker.io/"
  enable_token_authentication = true
  block_pushing_schema1       = true
  description                 = "Pull-through cache of Docker Hub"

  # Owned by project_repository in project.tf. Without this, every apply would
  # plan project_key -> null and pull the repository back out of the Project.
  lifecycle {
    ignore_changes = [project_key, project_environments]
  }
}

resource "artifactory_local_docker_v2_repository" "dev" {
  key             = "${var.repo_prefix}-docker-dev"
  description     = "Images built from main; not yet released"
  max_unique_tags = 20

  # Owned by project_repository in project.tf. Without this, every apply would
  # plan project_key -> null and pull the repository back out of the Project.
  lifecycle {
    ignore_changes = [project_key, project_environments]
  }
}

resource "artifactory_local_docker_v2_repository" "prod" {
  key         = "${var.repo_prefix}-docker-prod"
  description = "Released images; written only by promotion"

  # Owned by project_repository in project.tf. Without this, every apply would
  # plan project_key -> null and pull the repository back out of the Project.
  lifecycle {
    ignore_changes = [project_key, project_environments]
  }
}

# ---------------------------------------------------------------------------
# Groups: the ONLY thing Vault roles reference. A Vault-issued token carries
# scope applied-permissions/groups:<group>, so it can do exactly what the
# group can do, and nothing else. No human members.
# ---------------------------------------------------------------------------
resource "platform_group" "ci_readers" {
  name        = "ci-readers"
  description = "Vault-issued tokens for PR builds (pull only)"
}

resource "platform_group" "ci_publishers" {
  name        = "ci-publishers"
  description = "Vault-issued tokens for main builds (push to dev)"
}

resource "platform_group" "release_managers" {
  name        = "release-managers"
  description = "Vault-issued tokens for promotion (dev -> prod)"
}

# ---------------------------------------------------------------------------
# Permission targets.
# WRITE on a *remote* repo means "may populate the cache": without it, a pull
# of an image that is not cached yet fails even though READ is granted.
# ---------------------------------------------------------------------------
resource "platform_permission" "base_images" {
  name = "ci-base-images"
  artifact = {
    actions = {
      groups = [
        { name = platform_group.ci_readers.name, permissions = ["READ", "WRITE"] },
        { name = platform_group.ci_publishers.name, permissions = ["READ", "WRITE"] },
      ]
    }
    targets = [{ name = artifactory_remote_docker_repository.dockerhub.key, include_patterns = ["**"] }]
  }
}

resource "platform_permission" "dev_images" {
  name = "ci-dev-images"
  artifact = {
    actions = {
      groups = [
        # DELETE = overwrite: needed to re-push a moving tag such as :main.
        { name = platform_group.ci_publishers.name, permissions = ["READ", "WRITE", "ANNOTATE", "DELETE"] },
        { name = platform_group.release_managers.name, permissions = ["READ"] },
      ]
    }
    targets = [{ name = artifactory_local_docker_v2_repository.dev.key, include_patterns = ["**"] }]
  }
}

resource "platform_permission" "prod_images" {
  name = "release-prod-images"
  artifact = {
    actions = {
      groups = [
        { name = platform_group.release_managers.name, permissions = ["READ", "WRITE", "ANNOTATE"] },
      ]
    }
    targets = [{ name = artifactory_local_docker_v2_repository.prod.key, include_patterns = ["**"] }]
  }
}
