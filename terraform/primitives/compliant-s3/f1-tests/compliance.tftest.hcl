# Mocks use the provider schemas without AWS authentication. Every run is
# plan-only, so the suite neither creates cloud resources nor uses live state.
mock_provider "aws" {}
mock_provider "random" {}

# Keep names predictable and omit retention_days to exercise the dev default.
variables {
  project_name  = "cgep-lab"
  environment   = "dev"
  bucket_suffix = "f1test01"
}

run "dev_plan_attests_baseline" {
  command = plan

  assert {
    condition     = output.compliance_attestation.encryption_algorithm == "AES256"
    error_message = "[SC-28] The primary bucket should plan AES256 encryption."
  }

  assert {
    condition     = output.compliance_attestation.public_access_blocked
    error_message = "[AC-3] The primary bucket should plan a complete public access block."
  }

  assert {
    condition     = output.compliance_attestation.versioning_enabled
    error_message = "[CM-6] The primary bucket should plan versioning."
  }

  # Check the bucket and prefix as well as the expiry value. A 90-day rule
  # on the wrong bucket or prefix does not cover the delivered logs.
  assert {
    condition = (
      output.compliance_attestation.logging_target == "cgep-lab-dev-logs-f1test01" &&
      aws_s3_bucket_lifecycle_configuration.log.bucket == output.compliance_attestation.logging_target &&
      aws_s3_bucket_lifecycle_configuration.log.rule[0].status == "Enabled" &&
      aws_s3_bucket_lifecycle_configuration.log.rule[0].filter[0].prefix == aws_s3_bucket_logging.primary.target_prefix &&
      aws_s3_bucket_logging.primary.target_prefix == "access-logs/" &&
      output.compliance_attestation.retention_days == 90
    )
    error_message = "[AU-11] The dedicated log bucket should plan 90-day expiry for its access logs."
  }
}

# Test the exact production boundary to catch an off-by-one rejection.
run "prod_plan_accepts_retention_floor" {
  command = plan

  variables {
    environment    = "prod"
    retention_days = 365
  }

  assert {
    condition     = output.compliance_attestation.retention_days == 365
    error_message = "[AU-11] The production plan should configure the requested 365-day expiry."
  }
}

# Negative cases pass only when the named checkable object rejects the input.
# An unrelated plan error isn't proof that the intended guardrail fired.
run "reject_invalid_environment" {
  command = plan

  variables {
    environment = "qa"
  }

  expect_failures = [var.environment]
}

run "reject_short_retention" {
  command = plan

  variables {
    retention_days = 30
  }

  expect_failures = [var.retention_days]
}

run "reject_excessive_retention" {
  command = plan

  variables {
    retention_days = 3651
  }

  expect_failures = [var.retention_days]
}

run "reject_fractional_retention" {
  command = plan

  variables {
    retention_days = 90.5
  }

  expect_failures = [var.retention_days]
}

# 180 passes the general input range. Only the lifecycle precondition should
# reject it, which distinguishes the production rule from variable validation.
run "reject_prod_short_retention" {
  command = plan

  variables {
    environment    = "prod"
    retention_days = 180
  }

  expect_failures = [aws_s3_bucket_lifecycle_configuration.log]
}
