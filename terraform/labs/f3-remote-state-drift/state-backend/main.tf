# This root keeps its own state locally in the private run directory. It must
# be possible to create the backend before using it, and to remove it last.
terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 5.0" }
  }
}

variable "sandbox_account_id" {
  type        = string
  description = "Expected sandbox account ID from the AWS console."
  nullable    = false

  validation {
    condition     = can(regex("^[0-9]{12}$", var.sandbox_account_id))
    error_message = "sandbox_account_id must be a 12-digit AWS account ID."
  }
}

provider "aws" {
  region              = "us-east-2"
  allowed_account_ids = [var.sandbox_account_id]
}

# Choose the name once before planning so the full policy can be reviewed
# and validated by IAM Access Analyzer before the bucket is created.
variable "state_bucket_name" {
  type     = string
  nullable = false

  validation {
    condition     = can(regex("^cgep-f3-state-[0-9a-f]{16}$", var.state_bucket_name))
    error_message = "Use cgep-f3-state- followed by 16 random lowercase hex digits."
  }
}

variable "operator_role_arn" {
  type        = string
  description = "Sandbox IAM role ARN including its path, not the temporary STS session ARN."
  nullable    = false

  validation {
    # ArnNotEquals accepts patterns. Reject wildcards so the exception
    # cannot accidentally include every role in the sandbox.
    condition     = can(regex("^arn:aws:iam::${var.sandbox_account_id}:role/([A-Za-z0-9+=,.@_-]+/)*[A-Za-z0-9+=,.@_-]+$", var.operator_role_arn))
    error_message = "The state operator must be an IAM role in the expected sandbox."
  }
}

# Phase 2 has no GitHub access. Opt in only after the workload exists so
# the observer can be scoped to that single data bucket, not a wildcard.
variable "drift_data_bucket" {
  type    = string
  default = null

  validation {
    condition     = var.drift_data_bucket == null || can(regex("^cgep-f3-data-[a-z0-9-]+$", var.drift_data_bucket))
    error_message = "Use the F3 workload's bucket_name output, not the state bucket."
  }
}

locals {
  bucket_arn      = "arn:aws:s3:::${var.state_bucket_name}"
  drift_enabled   = var.drift_data_bucket != null
  drift_role_name = "cgep-f3-drift"
  drift_role_arn  = "arn:aws:iam::${var.sandbox_account_id}:role/${local.drift_role_name}"
}

resource "aws_s3_bucket" "state" {
  bucket = var.state_bucket_name
  # A normal destroy must fail rather than silently discard state history.
  force_destroy = false

  tags = {
    Project         = "cgep-lab"
    Environment     = "dev"
    ManagedBy       = "terraform"
    ComplianceScope = "cge-p-lab"
  }
}

# CP-10: preserve prior snapshots. The .tflock object coordinates writers;
# versioning is for recovery and does not replace that lock.
resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id

  versioning_configuration {
    status = "Enabled"
  }
}

# SC-28: even an apparently harmless Terraform output can end up in state.
resource "aws_s3_bucket_server_side_encryption_configuration" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "state" {
  bucket                  = aws_s3_bucket.state.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# AC-3: these statements only deny access. Even a read-only IAM permission
# cannot override an explicit bucket deny. When enabled, exempt the exact
# observer role; github.tf separately grants it only the current state read.
resource "aws_s3_bucket_policy" "state" {
  bucket = aws_s3_bucket.state.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "DenyInsecureTransport"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource  = [local.bucket_arn, "${local.bucket_arn}/*"]
        Condition = { Bool = { "aws:SecureTransport" = "false" } }
      },
      {
        Sid       = "DenyOtherObjectAccess"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource  = "${local.bucket_arn}/*"
        Condition = {
          ArnNotEquals = {
            "aws:PrincipalArn" = concat([var.operator_role_arn], local.drift_enabled ? [local.drift_role_arn] : [])
          }
        }
      }
    ]
  })

  # Both resources update bucket permissions; serialize the two API calls.
  depends_on = [aws_s3_bucket_public_access_block.state]
}

output "state_bucket_name" {
  value = aws_s3_bucket.state.id
}
