variable "name" {
  description = "Name prefix, e.g. secure-site-dev."
  type        = string
}

variable "source_dir" {
  description = "Folder containing the Lambda's app.py."
  type        = string
}

variable "log_retention_days" {
  type    = number
  default = 14
}

variable "deletion_protection" {
  description = "Stop the DynamoDB table from being deleted."
  type        = bool
  default     = false
}

variable "point_in_time_recovery" {
  description = "Continuous backups for the DynamoDB table."
  type        = bool
  default     = false
}

variable "kms_deletion_window_days" {
  description = "Days before a deleted KMS key is really gone (7-30)."
  type        = number
  default     = 7
}

variable "secret_recovery_window_days" {
  description = "Days a deleted secret can be restored. 0 deletes it at once."
  type        = number
  default     = 0
}

variable "throttle_rate" {
  description = "Steady-state requests per second allowed."
  type        = number
  default     = 5
}

variable "throttle_burst" {
  description = "Short burst of requests allowed."
  type        = number
  default     = 10
}
