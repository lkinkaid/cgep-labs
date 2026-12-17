# Compliant S3 primitive

Lab 2.3 creates a primary S3 bucket and a dedicated access-log bucket. [Community Lab F1][f1] adds Terraform guardrails without changing the existing resource addresses. The AWS Conftest encryption and public-access policies currently inspect root resources, so this adaptation leaves the buckets in the root instead of moving them into a child module as the upstream guide does.

| Control | Guardrail | On failure |
| --- | --- | --- |
| CM-6 | Validate project name and environment inputs | Plan error |
| AU-11 | Accept whole-day log expiry from 90 to 3650 days; require at least 365 in `prod` | Plan error |
| AU-11 | Require access logs to go to the dedicated log bucket, not the source bucket | Plan or apply error once the bucket names are known |
| SC-28 | Require the primary bucket's explicit encryption configuration to use AES256 or `aws:kms` | Plan or apply error |
| AC-3 | Require all four primary-bucket public-access block settings | Plan or apply error |
| CM-6 | Check that primary-bucket versioning remains enabled | Plan warning; test failure |

The default expiry is 90 days. A live `prod` plan must set `retention_days` to at least 365. Applying this configuration adds an enabled S3 lifecycle rule that expires objects under `access-logs/`, including eligible objects already present there. Review the delta before applying it to an existing bucket. The `compliance_attestation` output describes Terraform settings; it does not prove AWS delivered logs or that objects are immutable or protected from early deletion.

## Run Lab F1 without an AWS account

From this directory, with Terraform 1.7 or newer:

```bash
terraform fmt -check -recursive
terraform init -backend=false -input=false
terraform validate
terraform test -test-directory=f1-tests -no-color
```

The tests mock both providers and run only plans. Provider installation may require registry access, but the suite needs no AWS credentials and creates nothing to tear down. The explicit `f1-tests` directory keeps Terraform 1.7+ test syntax out of the existing Terraform 1.6.6 cloud gate. The separate `terraform-guardrails` workflow runs the same checks.

[f1]: https://github.com/GRCEngClub/cgep-community-labs/blob/main/guides/f1_terraform_module_guardrails.md
