# Contact form backend:
#   CloudFront /api/contact -> API Gateway (HTTP API) -> Lambda -> DynamoDB
# Data and secrets are encrypted with a customer managed KMS key.

terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
    archive = {
      source  = "hashicorp/archive"
      version = "~> 2.7"
    }
  }
}

data "aws_region" "current" {}

# --- Encryption key ----------------------------------------------------------

resource "aws_kms_key" "this" {
  description             = "${var.name}: contact messages and secrets"
  enable_key_rotation     = true
  deletion_window_in_days = var.kms_deletion_window_days
}

resource "aws_kms_alias" "this" {
  name          = "alias/${var.name}"
  target_key_id = aws_kms_key.this.key_id
}

# --- Database ----------------------------------------------------------------

resource "aws_dynamodb_table" "messages" {
  name                        = "${var.name}-contact-messages"
  billing_mode                = "PAY_PER_REQUEST"
  hash_key                    = "id"
  deletion_protection_enabled = var.deletion_protection

  attribute {
    name = "id"
    type = "S"
  }

  server_side_encryption {
    enabled     = true
    kms_key_arn = aws_kms_key.this.arn
  }

  point_in_time_recovery {
    enabled = var.point_in_time_recovery
  }
}

# --- Origin secret -----------------------------------------------------------
# CloudFront sends this value in a header; Lambda refuses requests without it,
# so calling the API Gateway URL directly (skipping the WAF) gets a 403.

resource "random_password" "origin_verify" {
  length  = 40
  special = false
}

resource "aws_secretsmanager_secret" "origin_verify" {
  name                    = "${var.name}/origin-verify"
  description             = "Header value CloudFront adds to API requests"
  kms_key_id              = aws_kms_key.this.arn
  recovery_window_in_days = var.secret_recovery_window_days
}

resource "aws_secretsmanager_secret_version" "origin_verify" {
  secret_id     = aws_secretsmanager_secret.origin_verify.id
  secret_string = random_password.origin_verify.result
}
