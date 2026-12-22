# Use the real provider schema, but never authenticate, refresh, or apply.
# Mock IDs used for wiring. Policy ARNs are derived from configured names.
mock_provider "aws" {
  override_during = plan

  mock_resource "aws_s3_bucket" {
    defaults = { id = "cgep-f5-evidence-0123456789abcdef" }
  }

  mock_resource "aws_lambda_function" {
    defaults = { arn = "arn:aws:lambda:us-east-2:000000000000:function:cgep-f5-access-review" }
  }
}

variables {
  sandbox_account_id     = "000000000000"
  evidence_bucket_suffix = "0123456789abcdef"
}

run "private_versioned_evidence" {
  command = plan

  assert {
    condition = (
      aws_s3_bucket.evidence.bucket == "cgep-f5-evidence-0123456789abcdef" &&
      !aws_s3_bucket.evidence.force_destroy &&
      one(aws_s3_bucket_versioning.evidence.versioning_configuration).status == "Enabled" &&
      one(one(aws_s3_bucket_server_side_encryption_configuration.evidence.rule).apply_server_side_encryption_by_default).sse_algorithm == "AES256" &&
      aws_s3_bucket_public_access_block.evidence.block_public_acls &&
      aws_s3_bucket_public_access_block.evidence.block_public_policy &&
      aws_s3_bucket_public_access_block.evidence.ignore_public_acls &&
      aws_s3_bucket_public_access_block.evidence.restrict_public_buckets
    )
    error_message = "The evidence bucket must remain private, versioned, encrypted, and protected from force-destroy."
  }

  assert {
    condition = one(jsondecode(aws_s3_bucket_policy.require_tls.policy).Statement) == {
      Sid       = "DenyInsecureTransport"
      Effect    = "Deny"
      Principal = "*"
      Action    = "s3:*"
      Resource  = ["arn:aws:s3:::cgep-f5-evidence-0123456789abcdef", "arn:aws:s3:::cgep-f5-evidence-0123456789abcdef/*"]
      Condition = {
        Bool = { "aws:SecureTransport" = "false", "aws:PrincipalIsAWSService" = "false" }
      }
    }
    error_message = "The TLS policy must deny insecure transport to the bucket and its objects."
  }

  assert {
    condition = (
      aws_lambda_function.collector.source_code_hash == data.archive_file.collector.output_base64sha256 &&
      one(aws_lambda_function.collector.environment).variables["EVIDENCE_BUCKET"] == "cgep-f5-evidence-0123456789abcdef" &&
      one(aws_lambda_function.collector.environment).variables["REPORT_PREFIX"] == "access-review" &&
      one(aws_lambda_function.collector.environment).variables["SANDBOX_ACCOUNT_ID"] == var.sandbox_account_id &&
      aws_cloudwatch_log_group.collector.retention_in_days == 14
    )
    error_message = "Lambda must track its package and write only to the configured lab evidence destination."
  }
}

run "roles_have_only_lab_permissions" {
  command = plan

  # Compare the full permission set so unexpected extra grants fail the test.
  assert {
    condition = {
      for statement in jsondecode(aws_iam_role_policy.collector.policy).Statement :
      statement.Sid => jsonencode({
        effect   = statement.Effect
        actions  = sort(try(tolist(statement.Action), [tostring(statement.Action)]))
        resource = statement.Resource
      })
      } == {
      ListUsers = jsonencode({
        effect = "Allow", actions = ["iam:ListUsers"], resource = "*"
      })
      ReadUserMetadata = jsonencode({
        effect = "Allow"
        actions = [
          "iam:GetLoginProfile",
          "iam:ListAccessKeys",
          "iam:ListAttachedUserPolicies",
          "iam:ListMFADevices",
          "iam:ListUserPolicies",
        ]
        resource = "arn:aws:iam::000000000000:user/*"
      })
      WriteReport = jsonencode({
        effect = "Allow", actions = ["s3:PutObject"], resource = "arn:aws:s3:::cgep-f5-evidence-0123456789abcdef/access-review/*"
      })
      WriteOwnLogs = jsonencode({
        effect   = "Allow"
        actions  = ["logs:CreateLogStream", "logs:PutLogEvents"]
        resource = "arn:aws:logs:us-east-2:000000000000:log-group:/aws/lambda/cgep-f5-access-review:log-stream:*"
      })
    }
    error_message = "Collector permissions must be limited to IAM inventory, writing its report prefix, and writing its own logs."
  }

  assert {
    condition = one(jsondecode(aws_iam_role.collector.assume_role_policy).Statement) == {
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "lambda.amazonaws.com" }
    }
    error_message = "Only the Lambda service should assume the collector role."
  }

  assert {
    condition = one(jsondecode(aws_iam_role_policy.scheduler.policy).Statement) == {
      Effect   = "Allow"
      Action   = "lambda:InvokeFunction"
      Resource = "arn:aws:lambda:us-east-2:000000000000:function:cgep-f5-access-review"
    }
    error_message = "Scheduler must only be allowed to invoke the F5 collector."
  }

  assert {
    condition = one(jsondecode(aws_iam_role.scheduler.assume_role_policy).Statement) == {
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "scheduler.amazonaws.com" }
      Condition = {
        StringEquals = { "aws:SourceAccount" = "000000000000" }
        ArnLike      = { "aws:SourceArn" = "arn:aws:scheduler:us-east-2:000000000000:schedule-group/cgep-f5-access-review" }
      }
    }
    error_message = "Scheduler trust must be limited to the expected account and F5 schedule group."
  }
}

run "monthly_schedule_is_disabled_by_default" {
  command = plan

  assert {
    condition = (
      toset(keys(aws_scheduler_schedule.collector)) == toset(["monthly"]) &&
      aws_scheduler_schedule.collector["monthly"].state == "DISABLED" &&
      aws_scheduler_schedule.collector["monthly"].schedule_expression == "cron(0 9 1 * ? *)" &&
      aws_scheduler_schedule.collector["monthly"].schedule_expression_timezone == "UTC" &&
      one(aws_scheduler_schedule.collector["monthly"].flexible_time_window).mode == "OFF"
    )
    error_message = "Default to one disabled monthly UTC schedule with no flexible delivery window."
  }
}

run "optional_one_time_check_uses_the_same_target" {
  command = plan

  variables {
    one_time_schedule_utc = "2030-01-02T03:04:00"
  }

  override_resource {
    target          = aws_iam_role.scheduler
    override_during = plan
    values          = { arn = "arn:aws:iam::000000000000:role/cgep-f5-access-review-scheduler" }
  }

  assert {
    condition = (
      aws_scheduler_schedule.collector["monthly"].state == "DISABLED" &&
      aws_scheduler_schedule.collector["once"].state == "ENABLED" &&
      aws_scheduler_schedule.collector["once"].schedule_expression == "at(2030-01-02T03:04:00)" &&
      aws_scheduler_schedule.collector["once"].schedule_expression_timezone == "UTC" &&
      aws_scheduler_schedule.collector["once"].group_name == aws_scheduler_schedule.collector["monthly"].group_name
    )
    error_message = "A one-time check must use the F5 group without enabling recurring collection."
  }

  # Assert the target fields we configure, not provider-computed nested defaults.
  assert {
    condition = alltrue([
      for schedule in aws_scheduler_schedule.collector : (
        one(schedule.target).arn == "arn:aws:lambda:us-east-2:000000000000:function:cgep-f5-access-review" &&
        one(schedule.target).role_arn == "arn:aws:iam::000000000000:role/cgep-f5-access-review-scheduler" &&
        jsondecode(one(schedule.target).input) == {
          schedule_arn   = "<aws.scheduler.schedule-arn>"
          scheduled_time = "<aws.scheduler.scheduled-time>"
          execution_id   = "<aws.scheduler.execution-id>"
          attempt_number = "<aws.scheduler.attempt-number>"
        }
      )
    ])
    error_message = "Both schedules must use the same target and role and send Scheduler's correlation fields."
  }

  # Decoding the JSON is not enough: Scheduler matches literal tokens in Input.
  assert {
    condition = alltrue([
      for schedule in aws_scheduler_schedule.collector : alltrue([
        for token in values(jsondecode(one(schedule.target).input)) :
        strcontains(one(schedule.target).input, token)
      ])
    ])
    error_message = "Scheduler context tokens must appear as literal text, not JSON Unicode escapes."
  }
}

run "reject_malformed_sandbox_id" {
  command = plan

  variables {
    sandbox_account_id = "not-an-account"
  }

  expect_failures = [var.sandbox_account_id]
}

run "reject_malformed_bucket_suffix" {
  command = plan

  variables {
    evidence_bucket_suffix = "not-hex"
  }

  expect_failures = [var.evidence_bucket_suffix]
}

run "reject_timestamp_with_offset" {
  command = plan

  variables {
    one_time_schedule_utc = "2030-01-02T03:04:00-05:00"
  }

  expect_failures = [var.one_time_schedule_utc]
}
