# Lab 5.4 — GCP Security Services Baseline

## Overview

This lab was intended to demonstrate three GCP security patterns:

- Organization Policy as a preventive control
- Workload Identity Federation (WIF) for keyless GitHub Actions authentication
- Data Access audit logging

The WIF and audit logging portions were successfully configured during the lab. The Organization Policy portion could not be completed because the available GCP environments did not provide the required organization-level permissions.

## What Was Successfully Implemented

The following components were created and validated during the lab:

- Workload Identity Pool for GitHub Actions
- GitHub OIDC provider
- Repository-scoped Workload Identity Federation condition
- `cgep-grc-gate-sa` service account
- `roles/viewer` assignment for the service account
- `roles/iam.workloadIdentityUser` binding for the trusted GitHub repository
- Data Access audit logging configuration for:
  - `storage.googleapis.com`
  - `cloudkms.googleapis.com`
  - `iam.googleapis.com`
- GitHub Actions WIF demo workflow using OIDC instead of a service-account JSON key

The Terraform-managed resources created during testing were later destroyed.

## Organization Policy Blocker

The lab also requires creation of these project-scoped Organization Policy constraints:

- `storage.uniformBucketLevelAccess`
- `iam.disableServiceAccountKeyCreation`
- `compute.requireOsLogin`

Terraform attempted to create these resources using `google_org_policy_policy`, but the GCP API returned:

```text
Permission 'orgpolicy.policies.create' denied
```

The three project-level policies are staged in [`org_policy.tf`](org_policy.tf) but have not been applied or verified in GCP. `enable_org_policy` defaults to `false`: the baseline still plans WIF and Data Access audit logging without managing Organization Policy. Opt in only in a dedicated sandbox project.

## Check the plans without GCP

From the repository root, with Terraform 1.11 or later (the tests mock values at plan time):

```sh
terraform -chdir=terraform/baselines/gcp init -backend=false -input=false
terraform -chdir=terraform/baselines/gcp fmt -check -recursive
terraform -chdir=terraform/baselines/gcp validate
terraform -chdir=terraform/baselines/gcp test
```

`init` downloads the Google provider if it isn't already installed. The tests use its real schema with a mocked provider. They need no GCP account, credentials, or API access and do not deploy anything. They check that the default plan skips Organization Policy but retains WIF and audit logging, and that opting in plans exactly three enforcing policies under the numeric sandbox project path. They cannot prove IAM permissions, policy propagation, or API enforcement.

## Run in a personal project (no organization required)

Use the same tenancy as the [CGE-GCP specialization setup](https://github.com/GRCEngClub/cgegcp/blob/main/docs/SETUP.md): one billed sandbox project on a personal Google account, with a project budget and alerts. That setup supports WIF and Data Access audit logging. It does **not** let a project without an organization enforce Organization Policy. The specialization [makes the same distinction](https://github.com/GRCEngClub/cgegcp/blob/main/docs/APPENDIX-ORGANIZATION.md#what-an-organization-changes).

1. In the [Google Cloud Console](https://console.cloud.google.com/), sign in with your personal account and create a new project. Link billing (use the Free Trial if eligible) and set a project budget. The specialization suggests $25 with alerts at 50%, 90%, and 100%; alerts don't cap spending.
2. List projects, copy the actual ID from the `PROJECT_ID` column, and confirm which project and account you're using. An `organization` row is not required for this path. Leave Organization Policy off even if Google automatically placed your personal project under a standalone organization.

   ```sh
   gcloud auth login
   gcloud projects list
   printf 'Paste your sandbox project ID: '
   read -r PROJECT_ID
   gcloud projects get-ancestors "$PROJECT_ID"
   ```

3. Once that command shows your intended sandbox, set up Terraform's Application Default Credentials (ADC) and enable the project-level APIs:

   ```sh
   gcloud auth application-default login
   gcloud services enable cloudresourcemanager.googleapis.com iam.googleapis.com \
     iamcredentials.googleapis.com cloudkms.googleapis.com storage.googleapis.com \
     --project="$PROJECT_ID"
   gcloud auth application-default set-quota-project "$PROJECT_ID"
   ```

4. From `terraform/baselines/gcp`, follow [the plan and apply steps](#2-plan-review-and-apply) with your actual project ID, your `OWNER/REPO`, and **`enable_org_policy = false`** in `sandbox.tfvars`. Expect WIF and audit logging additions and **no** `google_org_policy_policy` resources.
5. After applying, check the sandbox's audit logging configuration with `gcloud projects get-iam-policy "$PROJECT_ID" --format='json(auditConfigs)'`. In the trusted GitHub repository, run **Actions → GCP WIF Demo → Run workflow** on a branch with the input-based workflow. Enter the sandbox `project_id`, `terraform output -raw workload_identity_provider` as `workload_identity_provider`, and `terraform output -raw wif_service_account_email` as `service_account` (use the output values, not the commands). The last step should read the sandbox project through WIF. Record the audit log configuration and link the workflow run separately. Record Organization Policy as **staged, not applied**; a Terraform plan or CI gate is not an API enforcement test.
6. When finished, use the [reviewed destroy plan](#4-teardown) with the same variable file. Skip `gcloud org-policies list` on this path. If you want to reuse the project for the specialization, tear down this baseline first so two Terraform states don't manage the same audit logging configuration.

## Optional: Verify Organization Policy in an organization-backed sandbox

### 1. Confirm the project and permissions

1. Use a **new, empty, billed project under an organization you control**, not a work project or one with existing Terraform state. Google documents [standalone organizations](https://cloud.google.com/resource-manager/docs/standalone-organization-overview) for new Free Trial customers without a custom domain. For an existing account without an organization, a [Cloud Identity or Workspace organization](https://cloud.google.com/resource-manager/docs/creating-managing-organization) is another option. Check the project's ancestry rather than assuming that a personal account has (or lacks) an organization.
2. Have the organization admin grant your lab identity `roles/orgpolicy.policyAdmin` **on the organization**. Project Owner alone doesn't grant this role. For the rest of the baseline, follow the [Lab 5.4 project permission setup](https://github.com/GRCEngClub/cgep-labs/blob/main/guides/05_04_gcp_security_services.md#before-you-begin).
3. Authenticate both the CLI and Terraform's Application Default Credentials (ADC) as the intended lab identity. Use the exact sandbox project ID in every command:

   ```sh
   PROJECT_ID='replace-with-your-sandbox-project-id'
   gcloud auth login
   gcloud organizations list
   gcloud projects get-ancestors "$PROJECT_ID"
   ```

   If `get-ancestors` does not show the intended organization, leave `enable_org_policy` off. Once ancestry and permissions are confirmed:

   ```sh
   gcloud services enable cloudresourcemanager.googleapis.com orgpolicy.googleapis.com \
     iam.googleapis.com iamcredentials.googleapis.com cloudkms.googleapis.com \
     storage.googleapis.com --project="$PROJECT_ID"
   gcloud auth application-default login
   gcloud auth application-default set-quota-project "$PROJECT_ID"
   gcloud org-policies list --project="$PROJECT_ID"
   ```

   Record which policies are set directly on the project before applying. If any of the three target policies already exists at project scope, stop rather than trying to overwrite or adopt it. Policies may already be **effective** through inheritance or Google defaults; that's not the same as an existing project-level policy.

### 2. Plan, review, and apply

From `terraform/baselines/gcp`, create an ignored `sandbox.tfvars` with your own values:

```hcl
gcp_project       = "replace-with-your-sandbox-project-id"
github_repo       = "OWNER/REPO"
enable_org_policy = true
```

```sh
terraform init
terraform plan -var-file=sandbox.tfvars -out=sandbox.tfplan
```

Review the saved plan: check the project ID and the expected WIF and logging additions. With Organization Policy enabled, check the numeric project parent on all three enforcing policies; with it disabled, check that no Organization Policy resources appear. There should be no deletions or replacements in a clean sandbox. Only then run `terraform apply sandbox.tfplan`.

### 3. Verify and record evidence

Google says changes may take up to 15 minutes to enforce. Record both the project policy and the effective policy for each constraint:

```sh
for constraint in storage.uniformBucketLevelAccess \
  iam.disableServiceAccountKeyCreation compute.requireOsLogin; do
  gcloud org-policies describe "$constraint" --project="$PROJECT_ID" --format=json
  gcloud org-policies describe "$constraint" --project="$PROJECT_ID" --effective --format=json
done
```

Verify that all three are present at project scope and have an effective `spec.rules` entry with `enforce: true`. Re-run `terraform plan -var-file=sandbox.tfvars` and confirm no changes. A `PERMISSION_DENIED` here is not evidence of enforcement.

For an optional live rejection check, use a globally unique disposable bucket name and a lab identity that can create and delete buckets in the sandbox:

```sh
PROBE_BUCKET='replace-with-a-globally-unique-probe-bucket-name'
gcloud storage buckets create "gs://$PROBE_BUCKET" \
  --project="$PROJECT_ID" --location=us-central1 --no-uniform-bucket-level-access
```

Only an API denial that names the uniform bucket access constraint proves this check. If the bucket is unexpectedly created, keep it empty, remove it with `gcloud storage buckets delete "gs://$PROBE_BUCKET" --project="$PROJECT_ID"`, and investigate instead of reporting a pass. This probe tests storage only. Do not generate a service-account key or launch a VM for this staged verification; record the effective policy for those two constraints, not a live rejection.

After the live run, record the direct/effective results, any probe outcome, and teardown in a sanitized `evidence/lab-5-4/summary.md`. Don't commit raw Terraform state or plans, credential files, or unreviewed IAM output.

### 4. Teardown

Use the same variable file and keep the same `enable_org_policy` value for the destroy plan:

```sh
terraform plan -destroy -var-file=sandbox.tfvars -out=sandbox-destroy.tfplan
# After reviewing that this removes only the sandbox lab resources:
terraform apply sandbox-destroy.tfplan
# Only for the Organization Policy path:
gcloud org-policies list --project="$PROJECT_ID"
```

Confirm the three project-level overrides are gone. Inherited policies and Google defaults can remain effective after teardown. Terraform does not delete the project or revoke roles granted during sandbox setup.
