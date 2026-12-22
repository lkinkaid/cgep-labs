# Lab 5.4 — Personal GCP sandbox verification

Tenancy: a billed personal Google Cloud project with no organization.

| Check | Observed result |
| --- | --- |
| Deployment | The reviewed Terraform plan added eight resources with no changes or deletions. A subsequent live plan reported no changes. |
| Keyless GitHub authentication | The [manual GitHub Actions run](https://github.com/lkinkaid/cgep-labs/actions/runs/51152662754) passed. It used the active Workload Identity Federation provider scoped to `lkinkaid/cgep-labs`, impersonated the lab service account, and read the intended project with `gcloud projects describe`. No service-account key was used. |
| Data Access audit logging | A live `gcloud projects get-iam-policy` read showed `ADMIN_READ`, `DATA_READ`, and `DATA_WRITE` configured for `storage.googleapis.com`, `cloudkms.googleapis.com`, and `iam.googleapis.com`. This verifies configuration, not that audit events were generated or ingested. |
| Organization Policy | Staged in Terraform, not applied. No API-level rejection test ran in this project-only sandbox. |
| Teardown | The approved destroy plan removed all eight lab resources; `terraform state list` was empty afterward. Live GCP checks confirmed the lab service account, its project IAM grant, and the three audit configurations were gone. The WIF pool reported `DELETED`, and the provider was no longer found. The project remains active, with billing linked and all five setup APIs still enabled. |
