# The runbook starts with just this file, then adds backend.tf to move
# the existing workload's state without recreating the data bucket.
terraform {
  required_version = ">= 1.10" # Native S3 state locking via use_lockfile.

  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 5.0" }
  }
}

# Use the ID from the intended sandbox, not a lookup against the current
# session. Otherwise the check below would also accept a wrong-account login.
variable "sandbox_account_id" {
  type        = string
  description = "Expected AWS account ID, checked independently of the active credentials."
  nullable    = false

  validation {
    condition     = can(regex("^[0-9]{12}$", var.sandbox_account_id))
    error_message = "sandbox_account_id must be a 12-digit AWS account ID."
  }
}

# The regex above only checks the format. On a live run, the provider checks
# the account behind the credentials. The offline tests mock that provider.
provider "aws" {
  region              = "us-east-2"
  allowed_account_ids = [var.sandbox_account_id]
}

# Only this empty data bucket is a drift target. Never suspend versioning on
# the separate bucket that will hold Terraform state.
resource "aws_s3_bucket" "primary" {
  # The provider generates a unique suffix. checks/drift.jq recognizes the
  # prefix, then compares full bucket names across the plan snapshots.
  bucket_prefix = "cgep-f3-data-"

  # CM-6: use the same four tag keys as policies/cm6_required_tags_aws.rego.
  tags = {
    Project         = "cgep-lab"
    Environment     = "dev"
    ManagedBy       = "terraform"
    ComplianceScope = "cge-p-lab"
  }
}

# CM-6: keep the desired value fixed even when the live setting changes.
# Terraform tracks versioning separately from the bucket. The detector looks
# for this block's address, aws_s3_bucket_versioning.primary, in the plan.
resource "aws_s3_bucket_versioning" "primary" {
  # This reference ties the setting to the generated bucket name and tells
  # Terraform the bucket must exist before it can configure versioning.
  bucket = aws_s3_bucket.primary.id

  versioning_configuration {
    status = "Enabled"
  }
}

# SC-28: explicitly require S3-managed encryption (SSE-S3) so the planned
# setting can be tested without relying on the service default.
resource "aws_s3_bucket_server_side_encryption_configuration" "primary" {
  bucket = aws_s3_bucket.primary.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# AC-3: keep both routes to public access blocked: access control lists
# (ACLs) and bucket policies. The experiment changes only versioning.
resource "aws_s3_bucket_public_access_block" "primary" {
  bucket                  = aws_s3_bucket.primary.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

output "bucket_name" {
  description = "Disposable F3 data bucket, not the state backend."
  value       = aws_s3_bucket.primary.id
}
