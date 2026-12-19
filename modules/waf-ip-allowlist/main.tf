# WAF web ACL that blocks everything except an IP allow-list.
# CloudFront-scoped WAF must be created in us-east-1, so callers pass a
# us-east-1 provider in as `aws`.

terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

resource "aws_wafv2_ip_set" "allowed" {
  name               = "${var.name}-allowed-ips"
  description        = "IPs allowed to reach ${var.name}"
  scope              = "CLOUDFRONT"
  ip_address_version = "IPV4"
  addresses          = var.allowed_cidrs
}

resource "aws_wafv2_web_acl" "this" {
  name        = "${var.name}-allowlist"
  description = "Block everything except the allowed IPs"
  scope       = "CLOUDFRONT"

  default_action {
    block {
      custom_response {
        response_code            = 403
        custom_response_body_key = "access-denied"
      }
    }
  }

  custom_response_body {
    key          = "access-denied"
    content_type = "TEXT_PLAIN"
    content      = "403 Forbidden: this site is only open to an allow-listed IP address."
  }

  rule {
    name     = "allow-listed-ips"
    priority = 0

    action {
      allow {}
    }

    statement {
      ip_set_reference_statement {
        arn = aws_wafv2_ip_set.allowed.arn
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "${var.name}-allowed"
      sampled_requests_enabled   = true
    }
  }

  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = "${var.name}-web-acl"
    sampled_requests_enabled   = true
  }
}
