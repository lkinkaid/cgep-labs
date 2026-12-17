# Step 2: Write the base bucket and tags
# terraform/primitives/compliant-s3/variables.tf
variable "project_name" {
  type        = string
  description = "Short project identifier. Becomes part of bucket names and the Project tag."
  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{2,20}$", var.project_name))
    error_message = "[CM-6] project_name must be 3-21 lowercase alphanumerics or hyphens, starting with a letter."
  }
}

variable "environment" {
  type        = string
  description = "Deployment environment. Drives the Environment tag and downstream policy decisions."
  validation {
    condition     = contains(["dev", "staging", "prod"], var.environment)
    error_message = "[CM-6] environment must be one of: dev, staging, prod."
  }
}

variable "retention_days" {
  type        = number
  description = "Whole days before access-log objects expire; 90–3650, with a minimum of 365 in prod."
  default     = 90
  nullable    = false

  # Check the range for every environment here. The lifecycle resource
  # applies the stricter production floor before Terraform plans it.
  validation {
    condition     = var.retention_days == floor(var.retention_days) && var.retention_days >= 90 && var.retention_days <= 3650
    error_message = "[AU-11] retention_days must be a whole number from 90 through 3650."
  }
}

variable "bucket_suffix" {
  type        = string
  description = "Optional suffix to force a specific bucket name. Defaults to a random_id."
  default     = ""
}