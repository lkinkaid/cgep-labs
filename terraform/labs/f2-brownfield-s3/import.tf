# Adopt the existing bucket at a stable address. Remediation keeps the same
# address and local state so Terraform does not try to replace it.
import {
  to = aws_s3_bucket.imported
  id = var.imported_bucket_name
}
