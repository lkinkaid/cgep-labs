# Lab F5 — Scheduled IAM evidence

Adapted from the [community F5 guide](https://github.com/GRCEngClub/cgep-community-labs/blob/main/guides/f5_scheduled_evidence_automation.md). F3 checked whether infrastructure had drifted. F5 asks a different question: **can we collect evidence for an access review on a clock, even when nobody ships a change?** See the [live evidence and teardown summary](../../../evidence/lab-f5/summary.md) for what the sandbox run proved.

## How it works

**Lab control:** Collect a point-in-time inventory of IAM users every month at 09:00 UTC on the first (`cron(0 9 1 * ? *)`). Monthly is not the same as every 30 days. Collection gives a reviewer evidence; it does not perform, approve, or remediate an access review.

- **Trigger:** [EventBridge Scheduler](https://docs.aws.amazon.com/scheduler/latest/UserGuide/schedule-types.html) replaces the guide’s older scheduled rule. The monthly schedule stays disabled; an optional `one_time_schedule_utc` creates a separate timed test using the same Lambda target and payload shape.
- **Collector:** An on-demand Python 3.12 Lambda in `us-east-2` inventories all IAM users via pagination, including directly attached and inline policy names, console access, MFA enrollment, and access-key status and age (no key IDs). It flags console users without an enrolled MFA device and active keys older than 90 whole days. That threshold is a lab rule, not a NIST requirement. A missing login profile is expected for an API-only user; an unexpected IAM error aborts collection without writing a partial report. IAM can change during the collection window; this is not an atomic snapshot.
- **Permissions:** Use two roles. Scheduler can invoke only the F5 function; scope [Scheduler role trust](https://docs.aws.amazon.com/scheduler/latest/UserGuide/cross-service-confused-deputy-prevention.html) to the sandbox account and the dedicated schedule group. The collector can read only the IAM data it needs, write to `access-review/*` in the F5 bucket, and write to its own log group. It cannot mutate IAM or read or delete the reports.
- **Evidence storage:** A private S3 bucket uses SSE-S3, TLS enforcement, all four public-access blocks, and versioning. `force_destroy` is off and Lambda logs expire after 14 days. Each report is stored at `access-review/YYYY-MM-DD/<lambda-request-id>/report.json`; the response includes its S3 version ID. Version history helps recover prior reports; it is not Object Lock or proof of a retention period. Storage, requests, and logs can incur charges while the lab runs.

Keep this stack in its own Terraform root. It does not need F3’s backend or GitHub OIDC, F4’s Azure subscription, or the existing `grc-gate`.

## Verify offline

From the repository root, run these with Terraform 1.11+ and `uv`. Terraform downloads providers; `uv` installs boto3 for the local tests. The deployed zip contains only `collector.py` and uses Lambda’s bundled boto3. Neither test suite uses real AWS credentials.

```bash
cd terraform/labs/f5-scheduled-evidence
terraform fmt -check -recursive
terraform init -backend=false -input=false
terraform validate
terraform test
uv run --no-project --python 3.12 --with 'boto3>=1.34,<2' python -B -m unittest discover -s tests -v
```

The mocked plans check rendered policy scopes and the account ID input format. They cannot verify how AWS evaluates the policies, whether the active session is in the intended account, or whether Scheduler can deliver to Lambda.

## Build and verification checkpoints

| Phase | Done when |
| --- | --- |
| **1. Prep** | Agree on the collection scope, cadence, private evidence, and what counts as a scheduled run. Confirm local tools and the sandbox profile name. |
| **2. Build offline** | Terraform formats, initializes without a backend, validates, and passes mocked checks for the account guard, bucket protections, schedule, and role scopes. Python tests use fake AWS responses to cover pagination, zero users, both finding types, the 90-day boundary, an IAM failure that produces no report, and an S3 write failure that cannot report success. |
| **3. Live preflight and plan** | Verify the named sandbox profile against an independently sourced account ID, use that ID in Terraform’s `allowed_account_ids`, validate the rendered IAM policies with IAM Access Analyzer, and review a saved plan. Stop before apply. |
| **4. Deploy and prove both paths** | After approval, apply the reviewed plan. First invoke Lambda manually, check for a function error, read the S3 report privately, and compare the user count with a separate `aws iam list-users` call. Then set a near-term one-time schedule with the same target and role. With no manual calls in that window, correlate [Scheduler invocation metrics](https://docs.aws.amazon.com/scheduler/latest/UserGuide/monitoring-cloudwatch.html) with a new S3 report carrying the [scheduled time and execution ID](https://docs.aws.amazon.com/scheduler/latest/UserGuide/managing-schedule-context-attributes.html). An invoke response, a schedule in Terraform, or an invocation metric alone is not proof a scheduled report landed. |
| **5. Publish and tear down** | Save reviewed, sanitized observations in `evidence/lab-f5/` and link them from the root README. Remove or disable schedules first, then empty the disposable bucket of [both versions and delete markers](https://docs.aws.amazon.com/AmazonS3/latest/userguide/DeletingObjectVersions.html). Review the destroy plan and confirm the lab resources are gone and Terraform state is empty. |

### Before the live plan

Terraform, Python, AWS CLI v2, and `jq` are available locally, and `cgep-sandbox` is configured. A listed profile does not prove its session is valid or has deploy permissions. Earlier F2/F3 work used `us-east-2`; recheck access before building anything live. The sandbox needs permission to manage the F5 S3 bucket, log group, Lambda, Scheduler group and schedules, and the two IAM roles, including passing only those lab roles to their respective services.

```bash
aws sts get-caller-identity --profile cgep-sandbox --region us-east-2
```

Compare `Account` to the intended sandbox in the AWS console and confirm the identity is not root. If Terraform cannot use the `aws login` session directly, follow the [F2 temporary-credential handoff](../f2-brownfield-s3/README.md#1-verify-the-sandbox-without-creating-anything). Keep raw reports, plans, and state outside Git.

Generate `evidence_bucket_suffix` once with `openssl rand -hex 8` and keep it with `sandbox_account_id` in a private `.tfvars` file. Pass that same file to every later plan, including teardown. The explicit bucket name lets Terraform render all five policy documents before apply, so Access Analyzer checks the same policy JSON the saved plan would apply.

Before attaching the roles or bucket policy, validate their rendered JSON with IAM Access Analyzer. For the first deploy leave `one_time_schedule_utc` unset. After apply, [wait 15 minutes for initial S3 versioning to propagate](https://docs.aws.amazon.com/AmazonS3/latest/userguide/versioning-workflows.html) before invoking Lambda. Only after the manual check passes, review a separate plan with `one_time_schedule_utc` set to a future UTC time in `YYYY-MM-DDTHH:MM:SS` format (no `Z`). After capturing the scheduled result, remove that variable in a reviewed change to delete the one-time schedule.

## What to publish

| Evidence | What it supports |
| --- | --- |
| UTC collection time and aggregate IAM user count, cross-checked against IAM | AC-2: which population the collector observed and when. Zero IAM users is a valid result, not proof the account has no identities. |
| Counts of console users without MFA and active keys older than the threshold | AC-2: signals for a reviewer to investigate. Key age is not proof of rotation; enrollment is not proof MFA was used. |
| Synthetic example of directly attached and inline policy names | AC-6: a starting point for reviewing least privilege, not a determination of effective permissions. Groups, roles, federated users, and root are out of scope. |
| Separate manual and one-time schedule results, storage checks, and cleanup outcome | Shows which paths actually ran and whether the reports landed in versioned S3. One scheduled run does not prove monthly history. |

Publish only reviewed summaries or clearly labeled synthetic data. Do not publish account IDs, ARNs, bucket names, IAM user names, access-key IDs, or raw plan/state/log files. Keep reviewer decisions and follow-up actions separate from the collector’s output.
