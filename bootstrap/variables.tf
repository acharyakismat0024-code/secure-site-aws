variable "region" {
  description = "AWS region for the state bucket."
  type        = string
  default     = "us-east-1"
}

variable "state_bucket_name" {
  description = "Name for the state bucket. Leave null to use tfstate-<account-id>-<region>."
  type        = string
  default     = null
}

variable "project" {
  description = "Project name. Must match the environments' project variable."
  type        = string
  default     = "secure-site"
}

variable "github_repo" {
  description = "GitHub repo allowed to deploy, as owner/name. Leave null until the repo exists."
  type        = string
  default     = null

  validation {
    condition     = var.github_repo == null || can(regex("^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$", var.github_repo))
    error_message = "github_repo must look like owner/name."
  }
}
