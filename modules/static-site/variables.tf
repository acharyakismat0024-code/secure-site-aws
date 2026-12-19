variable "name" {
  description = "Name prefix, e.g. secure-site-dev."
  type        = string
}

variable "site_dir" {
  description = "Folder whose files are uploaded to the bucket."
  type        = string
}

variable "web_acl_arn" {
  description = "WAF web ACL to attach to the distribution."
  type        = string
}

variable "api_domain" {
  description = "API Gateway domain that /api/* is forwarded to (no https://)."
  type        = string
}

variable "origin_verify_header" {
  description = "Header CloudFront adds to API requests."
  type        = string
  default     = "x-origin-verify"
}

variable "origin_verify_value" {
  description = "Secret value of the origin header."
  type        = string
  sensitive   = true
}

variable "price_class" {
  description = "CloudFront price class."
  type        = string
  default     = "PriceClass_100"
}
