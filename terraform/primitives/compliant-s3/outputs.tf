# Step 4: Add the log bucket and turn on access logging
# terraform/primitives/compliant-s3/outputs.tf
output "bucket_arn" { value = aws_s3_bucket.primary.arn }
output "bucket_name" { value = aws_s3_bucket.primary.id }
output "log_bucket_arn" { value = aws_s3_bucket.log.arn }

# Keep the legacy encryption output and the versioning check aligned with the
# same resource values reported in the F1 attestation.
locals {
  primary_encryption_algorithm = one([
    for rule in aws_s3_bucket_server_side_encryption_configuration.primary.rule :
    rule.apply_server_side_encryption_by_default[0].sse_algorithm
  ])
  primary_versioning_enabled = one(aws_s3_bucket_versioning.primary.versioning_configuration).status == "Enabled"
}

output "encryption_algorithm" {
  description = "Server-side encryption algorithm in effect (SC-28 attestation)."
  value       = local.primary_encryption_algorithm
}

# Build evidence from the planned resources, not the requested inputs. For
# example, reporting var.retention_days would not show what expiry was configured.
output "compliance_attestation" {
  description = "Planned primary bucket settings and access-log expiry, not evidence of live enforcement."
  value = {
    encryption_algorithm = local.primary_encryption_algorithm
    versioning_enabled   = local.primary_versioning_enabled
    public_access_blocked = alltrue([
      aws_s3_bucket_public_access_block.primary.block_public_acls,
      aws_s3_bucket_public_access_block.primary.block_public_policy,
      aws_s3_bucket_public_access_block.primary.ignore_public_acls,
      aws_s3_bucket_public_access_block.primary.restrict_public_buckets,
    ])
    retention_days = aws_s3_bucket_lifecycle_configuration.log.rule[0].expiration[0].days
    logging_target = aws_s3_bucket_logging.primary.target_bucket
  }
}
