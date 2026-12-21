# This sandbox has no pre-existing GitHub OIDC provider. Do not create a
# duplicate or take ownership of a shared provider in another account.
resource "aws_iam_openid_connect_provider" "github" {
  count = local.drift_enabled ? 1 : 0

  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

# GitHub reports this repository's immutable subject prefix via the Actions
# OIDC customization API. Require the exact main branch, not a PR or tag.
resource "aws_iam_role" "drift" {
  count = local.drift_enabled ? 1 : 0
  name  = local.drift_role_name

  # Keep the ARN known at plan time for pre-apply Access Analyzer validation.
  depends_on = [aws_iam_openid_connect_provider.github]
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Principal = {
        Federated = "arn:aws:iam::${var.sandbox_account_id}:oidc-provider/token.actions.githubusercontent.com"
      }
      Action = "sts:AssumeRoleWithWebIdentity"
      Condition = {
        StringEquals = {
          "token.actions.githubusercontent.com:aud"      = "sts.amazonaws.com"
          "token.actions.githubusercontent.com:sub"      = "repo:lkinkaid@45435154/cgep-labs@1385782434:ref:refs/heads/main"
          "token.actions.githubusercontent.com:workflow" = "f3-drift-detection"
        }
      }
    }]
  })
}

resource "aws_iam_role_policy" "drift" {
  count = local.drift_enabled ? 1 : 0
  name  = "read-f3-state-and-bucket-settings"
  role  = aws_iam_role.drift[0].name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        # Terraform enumerates workspaces under env:/ on initialization.
        Sid       = "ListStateWorkspaces"
        Effect    = "Allow"
        Action    = "s3:ListBucket"
        Resource  = local.bucket_arn
        Condition = { StringEquals = { "s3:prefix" = "env:/" } }
      },
      {
        # Match backend.tf. No historical versions, lock file or state writes.
        Sid      = "ReadCurrentState"
        Effect   = "Allow"
        Action   = "s3:GetObject"
        Resource = "${local.bucket_arn}/lab-f3/compliant-s3/terraform.tfstate"
      },
      {
        # The AWS provider refreshes the bucket itself as well as the three
        # settings we manage. HeadBucket needs ListBucket, not GetObject.
        Sid      = "RefreshDataBucket"
        Effect   = "Allow"
        Resource = "arn:aws:s3:::${var.drift_data_bucket}"
        Action = [
          "s3:ListBucket", "s3:GetBucketLocation", "s3:GetBucketTagging",
          "s3:GetBucketVersioning", "s3:GetBucketPublicAccessBlock",
          "s3:GetEncryptionConfiguration", "s3:GetBucketPolicy", "s3:GetBucketAcl",
          "s3:GetBucketCORS", "s3:GetBucketWebsite", "s3:GetBucketLogging",
          "s3:GetAccelerateConfiguration", "s3:GetBucketRequestPayment",
          "s3:GetLifecycleConfiguration", "s3:GetReplicationConfiguration",
          "s3:GetBucketObjectLockConfiguration"
        ]
      }
    ]
  })
}

output "drift_role_arn" {
  value = local.drift_enabled ? local.drift_role_arn : null
}
