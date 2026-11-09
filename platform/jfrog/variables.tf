variable "jfrog_url" {
  description = "JFrog Platform URL, e.g. https://acme123.jfrog.io"
  type        = string
}

variable "project_key" {
  description = "JFrog Project key: 2-32 lowercase letters, digits or hyphens, starting with a letter."
  type        = string
  default     = "cidemo"
}

variable "repo_prefix" {
  description = "Prefix for repository keys."
  type        = string
  default     = "app"
}
