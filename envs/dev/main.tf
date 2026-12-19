locals {
  name = "${var.project}-${var.environment}"

  tags = {
    Project     = var.project
    Environment = var.environment
    ManagedBy   = "terraform"
  }

  # CI must pass allowed_ips. Locally, an empty list means "my current IP".
  # The list is sensitive (it's someone's IP); how many entries it has isn't.
  allowed_ip_count = nonsensitive(length(var.allowed_ips))
  allowed_cidrs = sensitive(local.allowed_ip_count > 0 ? [
    for ip in var.allowed_ips : strcontains(ip, "/") ? ip : "${ip}/32"
  ] : ["${trimspace(data.http.my_ip[0].response_body)}/32"])
}

provider "aws" {
  region = var.region

  default_tags {
    tags = local.tags
  }
}

provider "aws" {
  alias  = "us_east_1"
  region = "us-east-1"

  default_tags {
    tags = local.tags
  }
}

data "http" "my_ip" {
  count = local.allowed_ip_count == 0 ? 1 : 0
  url   = "https://checkip.amazonaws.com"

  lifecycle {
    postcondition {
      condition     = self.status_code == 200
      error_message = "Could not detect your public IP. Set allowed_ips instead."
    }
  }
}

module "firewall" {
  source = "../../modules/waf-ip-allowlist"
  providers = {
    aws = aws.us_east_1
  }

  name          = local.name
  allowed_cidrs = local.allowed_cidrs
}

module "contact_api" {
  source = "../../modules/contact-api"

  name                        = local.name
  source_dir                  = "${path.root}/../../lambda/contact_form"
  log_retention_days          = var.log_retention_days
  deletion_protection         = var.deletion_protection
  point_in_time_recovery      = var.point_in_time_recovery
  kms_deletion_window_days    = var.kms_deletion_window_days
  secret_recovery_window_days = var.secret_recovery_window_days
}

module "site" {
  source = "../../modules/static-site"

  name                = local.name
  site_dir            = "${path.root}/../../site"
  web_acl_arn         = module.firewall.web_acl_arn
  api_domain          = module.contact_api.api_domain
  origin_verify_value = module.contact_api.origin_verify_value
  price_class         = var.price_class
}
