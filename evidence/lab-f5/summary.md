# Lab F5 — Scheduled IAM evidence collection

- Run date (UTC): 2026-12-22
- Region: `us-east-2` · Terraform `1.17.3` · AWS provider `5.100.0`
- Source: F5 working tree based on `b43eafb` (not a committed deployment)

## What I observed

| Checkpoint | Observed result |
| --- | --- |
| Preflight and deploy | Verified the intended sandbox and a non-root assumed role. IAM Access Analyzer returned zero findings on the five policy documents in the saved plan. The first apply created 13 resources with the monthly schedule disabled. |
| Evidence bucket | S3 reported versioning enabled, default `AES256` encryption, all four public-access blocks enabled, and a nonpublic bucket policy. |
| Manual invocation at `03:42:49Z` | Lambda succeeded and returned 0 users and 0 findings. I retrieved the encrypted report by its S3 version ID, confirmed the returned counts, and independently verified that IAM listed 0 users. |
| One-time schedule at `03:47:00Z` | CloudWatch recorded one Scheduler invocation attempt in the scheduled minute. With no manual invocation in that window, a separate encrypted, versioned S3 report recorded collection at `03:47:15Z`, the matching scheduled time, and a resolved execution ID. It also had 0 IAM users and 0 findings; the independent inventory still returned 0 users. |

The scheduled report proves timed evidence collection without a deployment or manual invocation at the collection time. It does not prove a history of monthly runs, that a reviewer approved access, or that the account has no other identities. Positive MFA and key-age findings were tested with synthetic users offline, not observed in the sandbox. Directly attached policy names are an AC-6 review input, not a calculation of effective permissions.

## Teardown

I removed the elapsed one-time schedule and verified the remaining monthly schedule was disabled before deleting the two report versions by version ID. S3 then showed no object versions or delete markers. The reviewed destroy plan removed the remaining 13 Terraform resources (14 total including the one-time schedule).

At `03:53:29Z`, Terraform state listed no resources. Independent AWS reads confirmed the evidence bucket, Lambda, Scheduler group and both schedules, both IAM roles, and Lambda log group were gone.

The [sanitized results](results.json) record the observed counts and times. Raw IAM inventories, report objects, plan and state files, and resource identifiers were not added to Git.
