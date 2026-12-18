# F2 evidence summary template

This is a template, not evidence of a completed AWS run. After the lab, copy and fill out a sanitized summary under `evidence/lab-f2/`. Mark any step you did not run as **not run**. Do not include AWS account IDs, bucket names, local paths, credentials, raw Terraform plans or state, or downloaded objects.

- Date (UTC):
- Repository commit or reviewed revision:
- AWS region:
- Terraform and Conftest versions:

| Checkpoint | Record the observed result |
| --- | --- |
| Identity preflight | Whether the CLI and Terraform both matched the intended non-root sandbox |
| Adoption plan | Import/add/change/destroy counts and adoption plan-check result |
| After adoption | Whether state contained `aws_s3_bucket.imported` and the follow-up plan was a no-op |
| Before remediation | Conftest exit code and the control IDs that failed |
| Remediation plan | Import/add/change/destroy counts, remediation plan-check result, and proposed Conftest result |
| After remediation | Conftest outcome, whether the follow-up plan was a no-op, and the observed live settings |
| Sample object | Whether `cmp` confirmed the downloaded object was byte-for-byte unchanged |
| Cleanup | Whether the lab buckets were confirmed gone |

A configured logging destination does not prove that S3 delivered logs. If you separately observed delivery, record that as a separate check.
