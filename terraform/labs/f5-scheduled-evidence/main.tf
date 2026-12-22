terraform {
  required_version = ">= 1.11" # Mocked plans use override_during = plan.

  required_providers {
    aws     = { source = "hashicorp/aws", version = "~> 5.0" }
    archive = { source = "hashicorp/archive", version = "~> 2.0" }
  }
}

provider "aws" {
  region              = local.region
  allowed_account_ids = [var.sandbox_account_id]

  default_tags {
    tags = {
      Project         = "cgep-lab"
      Environment     = "dev"
      ManagedBy       = "terraform"
      ComplianceScope = "cge-p-lab"
    }
  }
}

variable "sandbox_account_id" {
  type        = string
  description = "Expected sandbox account ID, verified independently of the active credentials."
  nullable    = false

  validation {
    condition     = can(regex("^[0-9]{12}$", var.sandbox_account_id))
    error_message = "sandbox_account_id must be a 12-digit AWS account ID."
  }
}

variable "evidence_bucket_suffix" {
  type        = string
  description = "Random lowercase hex suffix selected once for this lab stack and reused for later plans."
  nullable    = false

  validation {
    condition     = can(regex("^[0-9a-f]{16}$", var.evidence_bucket_suffix))
    error_message = "evidence_bucket_suffix must be 16 lowercase hex digits (openssl rand -hex 8)."
  }
}

locals {
  region        = "us-east-2"
  name          = "cgep-f5-access-review"
  report_prefix = "access-review"

  # These policies reference configured names, not IDs computed by AWS at apply.
  # Access Analyzer can then check the exact policy documents from the saved plan.
  evidence_bucket_arn = "arn:aws:s3:::${aws_s3_bucket.evidence.bucket}"
  collector_log_arn   = "arn:aws:logs:${local.region}:${var.sandbox_account_id}:log-group:${aws_cloudwatch_log_group.collector.name}"
}

# AU-9 / AU-11: versioning preserves previous versions but is not Object Lock.
# Leave force_destroy off so teardown requires a deliberate review of the evidence.
resource "aws_s3_bucket" "evidence" {
  bucket        = "cgep-f5-evidence-${var.evidence_bucket_suffix}"
  force_destroy = false
}

resource "aws_s3_bucket_versioning" "evidence" {
  bucket = aws_s3_bucket.evidence.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "evidence" {
  bucket = aws_s3_bucket.evidence.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "evidence" {
  bucket                  = aws_s3_bucket.evidence.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_policy" "require_tls" {
  bucket = aws_s3_bucket.evidence.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "DenyInsecureTransport"
      Effect    = "Deny"
      Principal = "*"
      Action    = "s3:*"
      Resource  = [local.evidence_bucket_arn, "${local.evidence_bucket_arn}/*"]
      Condition = {
        Bool = {
          "aws:SecureTransport" = "false"
          # AWS can redact transport context for service-to-service requests.
          "aws:PrincipalIsAWSService" = "false"
        }
      }
    }]
  })

  depends_on = [aws_s3_bucket_public_access_block.evidence]
}

# Provision the log group instead of giving the function CreateLogGroup.
resource "aws_cloudwatch_log_group" "collector" {
  name              = "/aws/lambda/${local.name}"
  retention_in_days = 14
}

resource "aws_iam_role" "collector" {
  name = "${local.name}-collector"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "collector" {
  name = "read-inventory-write-report"
  role = aws_iam_role.collector.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        # ListUsers has no resource-level scope. The remaining IAM calls do.
        Sid      = "ListUsers"
        Effect   = "Allow"
        Action   = "iam:ListUsers"
        Resource = "*"
      },
      {
        Sid    = "ReadUserMetadata"
        Effect = "Allow"
        Action = [
          "iam:GetLoginProfile",
          "iam:ListAccessKeys",
          "iam:ListAttachedUserPolicies",
          "iam:ListMFADevices",
          "iam:ListUserPolicies",
        ]
        Resource = "arn:aws:iam::${var.sandbox_account_id}:user/*"
      },
      {
        Sid      = "WriteReport"
        Effect   = "Allow"
        Action   = "s3:PutObject"
        Resource = "${local.evidence_bucket_arn}/${local.report_prefix}/*"
      },
      {
        Sid      = "WriteOwnLogs"
        Effect   = "Allow"
        Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "${local.collector_log_arn}:log-stream:*"
      },
    ]
  })
}

data "archive_file" "collector" {
  type        = "zip"
  source_file = "${path.module}/src/collector.py"
  output_path = "${path.module}/.terraform/f5-collector.zip"
}

resource "aws_lambda_function" "collector" {
  function_name    = local.name
  role             = aws_iam_role.collector.arn
  runtime          = "python3.12"
  handler          = "collector.handler"
  filename         = data.archive_file.collector.output_path
  source_code_hash = data.archive_file.collector.output_base64sha256
  memory_size      = 256
  timeout          = 60

  environment {
    variables = {
      EVIDENCE_BUCKET    = aws_s3_bucket.evidence.id
      REPORT_PREFIX      = local.report_prefix
      SANDBOX_ACCOUNT_ID = var.sandbox_account_id
    }
  }

  depends_on = [
    aws_iam_role_policy.collector,
    aws_s3_bucket_versioning.evidence,
    aws_s3_bucket_server_side_encryption_configuration.evidence,
    aws_s3_bucket_policy.require_tls,
  ]
}

output "collector_function_name" {
  description = "F5 Lambda for the manual evidence check."
  value       = aws_lambda_function.collector.function_name
}

output "evidence_bucket_name" {
  description = "Private F5 bucket, not a Terraform state backend."
  value       = aws_s3_bucket.evidence.id
}

output "schedule_group_name" {
  description = "F5 Scheduler group for checking invocation metrics."
  value       = aws_scheduler_schedule_group.collector.name
}
