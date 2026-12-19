variable "project" {
  type    = string
  default = "secure-site"
}

variable "environment" {
  type = string

  validation {
    condition     = contains(["dev", "prod"], var.environment)
    error_message = "environment must be dev or prod."
  }
}

variable "region" {
  type    = string
  default = "us-east-1"
}

variable "allowed_ips" {
  description = "IPv4 addresses or CIDRs allowed in. Empty = detect the IP of whoever runs Terraform."
  type        = list(string)
  default     = []
  sensitive   = true # keeps the IP out of plan output and public CI logs
}

variable "price_class" {
  type    = string
  default = "PriceClass_100"
}

variable "log_retention_days" {
  type = number
}

variable "deletion_protection" {
  type = bool
}

variable "point_in_time_recovery" {
  type = bool
}

variable "kms_deletion_window_days" {
  type = number
}

variable "secret_recovery_window_days" {
  type = number
}
