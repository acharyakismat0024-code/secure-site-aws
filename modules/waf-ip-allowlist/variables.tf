variable "name" {
  description = "Name prefix, e.g. secure-site-dev."
  type        = string
}

variable "allowed_cidrs" {
  description = "IPv4 CIDRs allowed through, e.g. [\"203.0.113.10/32\"]."
  type        = list(string)

  validation {
    condition     = length(var.allowed_cidrs) > 0 && alltrue([for c in var.allowed_cidrs : can(cidrnetmask(c))])
    error_message = "allowed_cidrs needs at least one IPv4 CIDR, e.g. 203.0.113.10/32."
  }
}
