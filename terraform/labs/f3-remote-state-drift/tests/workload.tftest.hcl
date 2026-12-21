# Use the AWS provider schema, but never authenticate, refresh or apply.
mock_provider "aws" {}

variables {
  # This placeholder satisfies the format rule. It does not identify or
  # authorize access to an AWS account.
  sandbox_account_id = "000000000000"
}

# These assertions check what the code would deploy. The separate synthetic
# plan tests in checks/ cover what happens if AWS later differs from it.
run "versioning_baseline" {
  command = plan

  # The generated name isn't known yet, but its prefix is. Terraform exposes
  # the nested versioning block as a collection; one() reads its sole entry.
  assert {
    condition = (
      aws_s3_bucket.primary.bucket_prefix == "cgep-f3-data-" &&
      one(aws_s3_bucket_versioning.primary.versioning_configuration).status == "Enabled"
    )
    error_message = "[CM-6] Start with versioning enabled on the F3 data bucket."
  }

  assert {
    condition     = one(aws_s3_bucket_server_side_encryption_configuration.primary.rule).apply_server_side_encryption_by_default[0].sse_algorithm == "AES256"
    error_message = "[SC-28] The drift exercise must keep SSE-S3 enabled."
  }

  # Each flag protects a different access path or behavior. A single false
  # value must fail the test even if the other three flags are true.
  assert {
    condition = alltrue([
      aws_s3_bucket_public_access_block.primary.block_public_acls,
      aws_s3_bucket_public_access_block.primary.block_public_policy,
      aws_s3_bucket_public_access_block.primary.ignore_public_acls,
      aws_s3_bucket_public_access_block.primary.restrict_public_buckets,
    ])
    error_message = "[AC-3] All four public-access blocks must remain on."
  }
}

# This negative test passes only if the named input validation rejects the
# override. An unrelated plan error is not proof that the guardrail worked.
run "reject_malformed_account_id" {
  command = plan

  variables {
    sandbox_account_id = "not-an-account"
  }

  expect_failures = [var.sandbox_account_id]
}
