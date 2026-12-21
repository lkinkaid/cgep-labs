# The bootstrap is a separate Terraform root. Its tests do not initialize
# the workload backend, use a real role or read an existing state bucket.
mock_provider "aws" {}

variables {
  sandbox_account_id = "000000000000"
  operator_role_arn  = "arn:aws:iam::000000000000:role/lab/operator"
  state_bucket_name  = "cgep-f3-state-0123456789abcdef"
}

run "protect_state_history" {
  command = plan

  assert {
    condition = (
      !aws_s3_bucket.state.force_destroy &&
      one(aws_s3_bucket_versioning.state.versioning_configuration).status == "Enabled" &&
      one(aws_s3_bucket_server_side_encryption_configuration.state.rule).apply_server_side_encryption_by_default[0].sse_algorithm == "AES256"
    )
    error_message = "Keep versioned, encrypted snapshots and require explicit cleanup."
  }

  assert {
    condition = alltrue([
      aws_s3_bucket_public_access_block.state.block_public_acls,
      aws_s3_bucket_public_access_block.state.block_public_policy,
      aws_s3_bucket_public_access_block.state.ignore_public_acls,
      aws_s3_bucket_public_access_block.state.restrict_public_buckets,
    ])
    error_message = "All four public-access blocks must be enabled on the state bucket."
  }

  # Check the rendered policy, not just the input variable. The IAM path must
  # survive, and the object restriction must include both state and lock files.
  assert {
    condition = (
      jsondecode(aws_s3_bucket_policy.state.policy).Statement[0].Condition.Bool["aws:SecureTransport"] == "false" &&
      jsondecode(aws_s3_bucket_policy.state.policy).Statement[1].Condition.ArnNotEquals["aws:PrincipalArn"] == [var.operator_role_arn] &&
      length(aws_iam_openid_connect_provider.github) == 0 && length(aws_iam_role.drift) == 0 &&
      jsondecode(aws_s3_bucket_policy.state.policy).Statement[1].Resource == "arn:aws:s3:::${var.state_bucket_name}/*" &&
      alltrue([for s in jsondecode(aws_s3_bucket_policy.state.policy).Statement : s.Effect == "Deny" && s.Principal == "*" && s.Action == "s3:*"])
    )
    error_message = "Deny insecure transport and restrict state objects to the operator role."
  }
}

run "reject_data_bucket_as_backend" {
  command = plan

  variables {
    state_bucket_name = "cgep-f3-data-0123456789abcdef"
  }

  expect_failures = [var.state_bucket_name]
}

run "reject_wildcard_operator" {
  command = plan

  variables {
    operator_role_arn = "arn:aws:iam::000000000000:role/*"
  }

  expect_failures = [var.operator_role_arn]
}

run "opt_in_to_drift_reads" {
  command = plan

  variables {
    drift_data_bucket = "cgep-f3-data-example"
  }

  assert {
    condition = (
      jsondecode(aws_iam_role.drift[0].assume_role_policy).Statement[0].Condition.StringEquals["token.actions.githubusercontent.com:sub"] == "repo:lkinkaid@45435154/cgep-labs@1385782434:ref:refs/heads/main" &&
      jsondecode(aws_s3_bucket_policy.state.policy).Statement[1].Condition.ArnNotEquals["aws:PrincipalArn"] == [var.operator_role_arn, output.drift_role_arn]
    )
    error_message = "Trust only this repository's main branch and preserve operator access."
  }

  assert {
    condition = (
      jsondecode(aws_iam_role_policy.drift[0].policy).Statement[1].Resource == "arn:aws:s3:::${var.state_bucket_name}/lab-f3/compliant-s3/terraform.tfstate" &&
      jsondecode(aws_iam_role_policy.drift[0].policy).Statement[2].Resource == "arn:aws:s3:::${var.drift_data_bucket}" &&
      alltrue([for action in flatten([for s in jsondecode(aws_iam_role_policy.drift[0].policy).Statement : s.Action]) :
      can(regex("^s3:(Get[A-Za-z]+|ListBucket)$", action))])
    )
    error_message = "The observer may only read current state and inspect the lab bucket."
  }
}
