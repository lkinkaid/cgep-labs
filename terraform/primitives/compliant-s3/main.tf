# Step 2: Write the base bucket and tags
# terraform/primitives/compliant-s3/main.tf
# F1 keeps the buckets at the root so the existing AWS Conftest encryption
# and public-access rules still see them. Those rules don't traverse child modules.
terraform {
  required_version = ">= 1.6"
  required_providers {
    aws    = { source = "hashicorp/aws", version = "~> 5.0" }
    random = { source = "hashicorp/random", version = "~> 3.6" }
  }
}

provider "aws" {
  region = "us-east-1"

  # CM-6: Configuration settings, required compliance tags applied to every
  # taggable resource by default. Removes the chance of forgetting them.
  default_tags {
    tags = {
      Project         = var.project_name
      Environment     = var.environment
      ManagedBy       = "terraform"
      ComplianceScope = "cge-p-lab"
    }
  }
}

resource "random_id" "bucket_suffix" {
  byte_length = 4
}

locals {
  effective_suffix = var.bucket_suffix != "" ? var.bucket_suffix : random_id.bucket_suffix.hex
  primary_name     = "${var.project_name}-${var.environment}-data-${local.effective_suffix}"
  log_name         = "${var.project_name}-${var.environment}-logs-${local.effective_suffix}"
}

resource "aws_s3_bucket" "primary" {
  bucket = local.primary_name
}

# Step 3: Add encryption, versioning, and the public access block
# terraform/primitives/compliant-s3/main.tf (continued)

# SC-28: Protection of information at rest.
# AES-256 keeps this lab simple. The commented block below shows how you'd
# switch to KMS-managed keys, covered in a later lab.
resource "aws_s3_bucket_server_side_encryption_configuration" "primary" {
  bucket = aws_s3_bucket.primary.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }

  # KMS teaser:
  # rule {
  #   apply_server_side_encryption_by_default {
  #     sse_algorithm     = "aws:kms"
  #     kms_master_key_id = aws_kms_key.bucket.arn
  #   }
  #   bucket_key_enabled = true
  # }

  lifecycle {
    # Check the resource's planned algorithm, not just the presence of an
    # encryption resource. A missing or malformed rule must not pass.
    postcondition {
      condition = try(contains(
        ["AES256", "aws:kms"],
        one(self.rule).apply_server_side_encryption_by_default[0].sse_algorithm,
      ), false)
      error_message = "[SC-28] The primary bucket must explicitly use AES256 or aws:kms encryption at rest."
    }
  }
}

# CM-6: Versioning preserves prior object states for recovery and audit.
resource "aws_s3_bucket_versioning" "primary" {
  bucket = aws_s3_bucket.primary.id
  versioning_configuration {
    status = "Enabled"
  }
}

# F1 uses versioning to show the advisory case: an ordinary plan warns and
# can continue, but terraform test fails if the planned setting regresses.
check "primary_bucket_versioning" {
  assert {
    condition     = local.primary_versioning_enabled
    error_message = "[CM-6] Primary bucket versioning should remain enabled."
  }
}

# AC-3: Access control, explicit deny on every public access vector.
resource "aws_s3_bucket_public_access_block" "primary" {
  bucket                  = aws_s3_bucket.primary.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true

  lifecycle {
    # A partially configured block still leaves gaps. Require both ACL and
    # bucket-policy protections rather than checking only one flag.
    postcondition {
      condition = alltrue([
        self.block_public_acls,
        self.block_public_policy,
        self.ignore_public_acls,
        self.restrict_public_buckets,
      ])
      error_message = "[AC-3] The primary bucket must enable all four public access block settings."
    }
  }
}

# Step 4: Add the log bucket and turn on access logging
# terraform/primitives/compliant-s3/main.tf (continued)

# AU-3 / AU-6: Content of audit records + audit review.
resource "aws_s3_bucket" "log" {
  bucket = local.log_name
}

resource "aws_s3_bucket_ownership_controls" "log" {
  bucket = aws_s3_bucket.log.id
  rule {
    object_ownership = "BucketOwnerPreferred"
  }
}

resource "aws_s3_bucket_acl" "log" {
  depends_on = [aws_s3_bucket_ownership_controls.log]
  bucket     = aws_s3_bucket.log.id
  acl        = "log-delivery-write"
}

resource "aws_s3_bucket_server_side_encryption_configuration" "log" {
  bucket = aws_s3_bucket.log.id
  rule {
    apply_server_side_encryption_by_default { sse_algorithm = "AES256" }
  }
}

resource "aws_s3_bucket_public_access_block" "log" {
  bucket                  = aws_s3_bucket.log.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_logging" "primary" {
  # S3 takes bucket names here. Use the configured names rather than the
  # provider-computed IDs so a fixed test suffix makes the wiring known at plan time.
  bucket        = aws_s3_bucket.primary.bucket
  target_bucket = aws_s3_bucket.log.bucket
  target_prefix = "access-logs/"

  lifecycle {
    # Check the proposed destination itself: sending logs back to the source
    # can generate more access logs, and another bucket would miss our expiry rule.
    postcondition {
      condition     = self.target_bucket == aws_s3_bucket.log.bucket && self.bucket != self.target_bucket
      error_message = "[AU-11] Access logs must go to the dedicated log bucket, not the source bucket."
    }
  }
}

# AU-11: Configure expiry for access logs, not immutable retention. Applying
# this to an existing bucket can expire eligible objects already under the prefix.
resource "aws_s3_bucket_lifecycle_configuration" "log" {
  bucket = aws_s3_bucket.log.bucket

  rule {
    id     = "au11-audit-record-retention"
    status = "Enabled"

    # Follow the logging resource's prefix so a path change doesn't leave
    # newly delivered logs outside the lifecycle rule.
    filter {
      prefix = aws_s3_bucket_logging.primary.target_prefix
    }

    expiration {
      days = var.retention_days
    }
  }

  lifecycle {
    # This rule depends on two variables. Terraform 1.6 can check that here
    # but can't reference environment from retention_days variable validation.
    precondition {
      condition     = var.environment != "prod" || var.retention_days >= 365
      error_message = "[AU-11] retention_days must be at least 365 when environment is prod."
    }
  }
}
