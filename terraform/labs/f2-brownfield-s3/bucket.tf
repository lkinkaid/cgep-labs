# Adoption only: match the bucket created by the runbook without taking
# ownership of its tags, encryption, public-access settings, or logging yet.
resource "aws_s3_bucket" "imported" {
  bucket = var.imported_bucket_name
}
