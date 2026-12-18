locals {
  required_tags = {
    Project         = "cgep-lab"
    Environment     = "dev"
    ManagedBy       = "terraform"
    ComplianceScope = "cge-p-lab"
  }
}

# CM-6: Add the required tags at the existing address. The bucket name and
# address must not change between adoption and remediation.
resource "aws_s3_bucket" "imported" {
  bucket = var.imported_bucket_name
  tags   = local.required_tags
}

# SC-28: Own the existing SSE-S3 setting explicitly instead of relying on
# the AWS default. imports.tf adopts this configuration without clearing it.
resource "aws_s3_bucket_server_side_encryption_configuration" "imported" {
  bucket = aws_s3_bucket.imported.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# AC-3: Bring the existing four block settings under Terraform management.
resource "aws_s3_bucket_public_access_block" "imported" {
  bucket                  = aws_s3_bucket.imported.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# CM-6: Protect future object revisions without rewriting the sample object.
resource "aws_s3_bucket_versioning" "imported" {
  bucket = aws_s3_bucket.imported.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket" "log" {
  bucket = "${var.imported_bucket_name}-logs"
  tags   = local.required_tags
}

resource "aws_s3_bucket_server_side_encryption_configuration" "log" {
  bucket = aws_s3_bucket.log.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "log" {
  bucket                  = aws_s3_bucket.log.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# AU-3: Keep the log bucket's default BucketOwnerEnforced ownership. Grant
# the S3 log delivery service only the destination prefix, and only for the
# source bucket in this sandbox, rather than enabling bucket ACLs.
resource "aws_s3_bucket_policy" "log_delivery" {
  bucket = aws_s3_bucket.log.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "logging.s3.amazonaws.com" }
      Action    = "s3:PutObject"
      Resource  = "${aws_s3_bucket.log.arn}/access-logs/*"
      Condition = {
        ArnEquals    = { "aws:SourceArn" = aws_s3_bucket.imported.arn }
        StringEquals = { "aws:SourceAccount" = var.sandbox_account_id }
      }
    }]
  })
}

resource "aws_s3_bucket_logging" "imported" {
  bucket        = aws_s3_bucket.imported.id
  target_bucket = aws_s3_bucket.log.id
  target_prefix = "access-logs/"

  # Terraform cannot infer that AWS needs the destination policy before it
  # accepts the logging configuration.
  depends_on = [aws_s3_bucket_policy.log_delivery]
}

output "log_bucket_name" {
  description = "Dedicated bucket receiving the adopted bucket's access logs."
  value       = aws_s3_bucket.log.id
}
