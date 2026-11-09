output "repositories" {
  value = {
    base = artifactory_remote_docker_repository.dockerhub.key
    dev  = artifactory_local_docker_v2_repository.dev.key
    prod = artifactory_local_docker_v2_repository.prod.key
  }
}

output "project" {
  value = project_project.demo.key
}

output "groups" {
  value = {
    pull    = platform_group.ci_readers.name
    publish = platform_group.ci_publishers.name
    promote = platform_group.release_managers.name
  }
}
