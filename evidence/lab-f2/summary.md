# Lab F2 — Brownfield S3 adoption and remediation

- Run date (UTC): 2026-12-18
- Reviewed revision: F2 working tree based on `9bd348a`
- AWS region: `us-east-2`
- Tools: Terraform `1.17.3`, AWS provider `5.100.0`, Conftest `dev` (OPA `1.21.1`)

| Checkpoint | Observed result |
| --- | --- |
| Identity preflight | The AWS CLI and Terraform both resolved to the intended sandbox using temporary credentials for a non-root role. |
| Adoption | The saved plan check passed. Terraform imported `aws_s3_bucket.imported`: **1 imported, 0 added, 0 changed, 0 destroyed**. State contained only that address, and the next plan was a no-op. |
| Before remediation | Conftest exited `1`: SC-28 and AC-3 each found a protection that was not yet managed in Terraform, and CM-6 found missing required tags. AWS already had AES256 and all four public-access blocks enabled. |
| Remediation | The saved plan passed the no-deletion check and all three Conftest checks. Terraform applied **2 imports, 6 additions, 1 in-place change, 0 destroys**. Both existing protections were imported without changing their settings. |
| After remediation | Terraform reported no changes, and Conftest exited `0` for all three policies. S3 returned AES256, all four public-access blocks, and all four required tags for both buckets. The source bucket reported versioning enabled and access logging configured to the dedicated bucket. |
| Sample object | `cmp` confirmed the downloaded synthetic CSV matched the original byte-for-byte. |
| Cleanup | Removed the synthetic sample and verified both buckets were empty. Terraform destroyed the two lab buckets and seven associated resources. Neither bucket appeared in the sandbox listing; both returned `404` to `HeadBucket`. Terraform state contained no managed resources. |

The logging API check verified the configured destination, not actual log delivery. No log objects were present at cleanup. Raw plans, state, and cloud responses were kept outside the repository.
