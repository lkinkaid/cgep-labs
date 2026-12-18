terraform {
  required_version = ">= 1.6"

  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 5.0" }
  }
}

provider "aws" {
  # Match the CLI-created fixture and keep the source and log buckets together.
  region = "us-east-2"

  # Match the independent sandbox account ID, even if the wrong credential
  # source takes precedence over the named CLI profile.
  allowed_account_ids = [var.sandbox_account_id]
}

variable "sandbox_account_id" {
  type        = string
  description = "The expected 12-digit AWS account ID for this disposable sandbox."
  nullable    = false

  validation {
    condition     = can(regex("^[0-9]{12}$", var.sandbox_account_id))
    error_message = "sandbox_account_id must be a 12-digit AWS account ID."
  }
}

variable "imported_bucket_name" {
  type        = string
  description = "The name of the disposable S3 bucket created outside Terraform for F2."
  nullable    = false

  validation {
    condition     = can(regex("^cgep-f2-[0-9a-f]{16}$", var.imported_bucket_name))
    error_message = "Use the F2 fixture bucket name: cgep-f2- followed by 16 lowercase hexadecimal characters."
  }
}
