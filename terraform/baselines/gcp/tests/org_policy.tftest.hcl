# Use the Google provider schema, but do not authenticate or call any GCP APIs.
mock_provider "google" {
  override_during = plan

  mock_data "google_project" {
    defaults = { number = "123456789012" }
  }
}

variables {
  gcp_project = "cgep-lab-sandbox"
  github_repo = "example/cgep-labs"
}

run "default_skips_org_policy" {
  command = plan

  assert {
    condition = (
      length(google_org_policy_policy.baseline) == 0 &&
      length(data.google_project.org_policy_target) == 0
    )
    error_message = "The default plan must not create Organization Policies or look up their project number."
  }

  assert {
    condition = (
      google_iam_workload_identity_pool_provider.github.attribute_condition == "assertion.repository == \"example/cgep-labs\"" &&
      google_project_iam_audit_config.storage.service == "storage.googleapis.com" &&
      google_project_iam_audit_config.kms.service == "cloudkms.googleapis.com" &&
      google_project_iam_audit_config.iam.service == "iam.googleapis.com"
    )
    error_message = "Skipping Organization Policy must leave repository-scoped WIF and Data Access logging in the plan."
  }
}

run "opt_in_enforces_three_project_policies" {
  command = plan

  variables {
    enable_org_policy = true
  }

  assert {
    condition = toset(keys(google_org_policy_policy.baseline)) == toset([
      "storage.uniformBucketLevelAccess",
      "iam.disableServiceAccountKeyCreation",
      "compute.requireOsLogin",
    ])
    error_message = "Opting in must plan exactly the three Lab 5.4 constraints."
  }

  assert {
    condition = alltrue([
      for constraint, policy in google_org_policy_policy.baseline :
      policy.parent == "projects/123456789012" &&
      policy.name == "projects/123456789012/policies/${constraint}" &&
      one(one(policy.spec).rules).enforce == "TRUE"
    ])
    error_message = "Each constraint must have an enforcing rule and use the canonical numeric sandbox project path."
  }
}
