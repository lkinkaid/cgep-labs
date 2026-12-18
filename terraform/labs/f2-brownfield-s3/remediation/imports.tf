# These settings are already present on the new S3 fixture. Import them
# separately so the plan distinguishes existing protections from new changes.
import {
  to = aws_s3_bucket_server_side_encryption_configuration.imported
  id = var.imported_bucket_name
}

import {
  to = aws_s3_bucket_public_access_block.imported
  id = var.imported_bucket_name
}
