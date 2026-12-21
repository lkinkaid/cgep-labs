# Lab F3 — remote state and drift detection

- Run date (UTC): 2026-12-21
- Revision: F3 working tree based on `f8e10a1` (not a committed deployment)
- Region: `us-east-2` · Terraform `1.17.3` · AWS provider `5.100.0`

## Phase 2 — migration baseline

| Checkpoint | Observed result |
| --- | --- |
| Identity | Verified the expected sandbox and non-root assumed role before applying. Both providers restrict the allowed AWS account. |
| Local deployment | Workload: 4 additions. Separate backend bootstrap: 5 additions. No changes or deletions. Both creation plans passed the repository’s SC-28, AC-3 and CM-6 Conftest checks. |
| State protection | S3 reported versioning `Enabled`, default `AES256` encryption, all four public-access blocks on, and a nonpublic policy. The applied policy matched the reviewed policy denying non-TLS requests and object access outside the operator role. IAM Access Analyzer returned no findings. |
| Initial refresh | Terraform proposed no changes, but the detector returned `error` because `resource_drift` was nonempty. After checking the differences against S3, we applied reviewed refresh-only plans to local state: 0 added, 0 changed, 0 destroyed in each root. |
| Local baseline | At `13:57:03Z` the workload plan exited `0`, all four resource actions were `no-op`, and the detector reported `clean` with versioning `Enabled`. The bootstrap plan also showed no changes. |
| Migration | Confirmed the destination contained no versions or delete markers. `terraform init -migrate-state` copied the local workload state to S3 at `14:11:03Z`. The new object had a version ID and `AES256` encryption. The bootstrap state stayed local. |
| State continuity | All four addresses matched, including from an independent backend initialization. The local snapshot and remote state matched except for `lineage` and `serial` (6 locally, 1 remotely). The entire remote state returned by Terraform matched the object downloaded directly from S3. |
| Native locking | The remote plan created a new `.tflock` version at `14:11:51Z` and released it at `14:11:55Z` (latest delete marker). The state object version did not change. Concurrent writers were not tested. |
| Remote baseline | At `14:11:51Z` the plan exited `0`: **0 to add, 0 to change, 0 to destroy**, with four `no-op` actions and no observed drift. The detector reported `clean`. S3 confirmed the same empty data bucket with versioning `Enabled`. All three Conftest checks passed again. |

The initial bucket snapshot predated the separate versioning setting. S3 also returned `false` for an initially unset bucket-key flag under SSE-S3. The bootstrap snapshot additionally picked up the separately managed bucket policy. These were initial state discrepancies, **not** the deliberate suspension exercise.

## Phase 3 — manual drift detection (CM-3 / CM-6)

The [paired detector reports](phase3.json) come from live plans against the same workload and inputs, not the synthetic fixture. Times are UTC on the run date above.

| Time | Checkpoint | Observed result |
| --- | --- | --- |
| `14:30:23Z` | Before the change | All four actions were `no-op`. Terraform and the detector exited `0`. S3 reported versioning `Enabled` on both buckets. The data bucket had no object versions or delete markers. |
| `14:30:46Z` | Out-of-band change | The AWS CLI suspended versioning on the data bucket only. S3 confirmed `Suspended` on the data bucket and `Enabled` on the state bucket. Both retained AES256 encryption and all four public-access blocks. |
| `14:31:10Z` | Detection | Terraform and the detector exited `2`. The detector classified the change as `drift`: saved `Enabled` → observed `Suspended` → proposed `Enabled`. Terraform proposed **0 to add, 1 to change, 0 to destroy**. |
| `14:31:14Z` | Lock release | S3 recorded the lock's delete marker. The state object's version ID and the full state pulled before and after the exercise matched. Saved versioning remained `Enabled`. |

Terraform reported the same live change twice in `resource_drift`: once on the bucket and once on its dedicated versioning resource. Only `aws_s3_bucket_versioning.primary` needed an in-place update. Conftest still passed SC-28, AC-3 and the CM-6 **tag** check. None of those rules tests live versioning.

## Phase 4 — GitHub Actions detection

At `15:25:38Z` I started the [workflow runner](../../terraform/labs/f3-remote-state-drift/checks/run-drift.sh) locally with the sandbox operator's temporary credentials. It initialized a fresh working directory and returned `2` with the same `drift` report as Phase 3. The state bucket's version and delete-marker history, including lock files, was unchanged.

- The workflow passed `actionlint`. The offline tests exercised eight runner cases, including a failed plan, failed JSON export and invalid backend inputs. The evidence step was replayed locally with clean, drift and missing-result inputs.
- With GitHub access off, the bootstrap plan was a no-op. After [PR #8](https://github.com/lkinkaid/cgep-labs/pull/8) landed, a fresh opt-in plan added three IAM resources and updated only the state bucket policy to allow the observer to read current state.
- IAM Access Analyzer reported no findings for the permissions or bucket policy. The trust policy returned one suggestion, `CONFIRM_AUDIENCE_CLAIM_TYPE`: the STS audience already uses single-valued `StringEquals` without a set qualifier.
- IAM simulation allowed the current state read and bucket-setting reads. State writes, lock-file access, older state versions and changing versioning were implicitly denied. Simulation does not prove that GitHub can assume the role.

The two runs used the same revision, `40879a8`, and were manually dispatched. The nightly schedule was configured but not exercised.

| Run | Workflow result | Downloaded detector artifact |
| --- | --- | --- |
| [Before remediation](https://github.com/lkinkaid/cgep-labs/actions/runs/50835611963) | Expected failure: OIDC succeeded and the detector failed on the deliberate suspension | `drift`, `Enabled → Suspended → Enabled`, Terraform exit `2` |
| [After remediation](https://github.com/lkinkaid/cgep-labs/actions/runs/50841016193) | Success | `clean`, observed `Enabled`, Terraform exit `0` |

## Phase 5 — remediation

Applied a reviewed plan with one in-place update to restore data-bucket versioning. S3 confirmed `Enabled`. The first post-apply plan proposed no changes, but the detector correctly rejected it because the bucket's saved versioning snapshot was stale. A reviewed refresh-only apply recorded the restored setting without changing AWS resources. A fresh local plan and the second GitHub run both confirmed the clean baseline.

## Phase 6 — teardown

- Disabled the F3 workflow and confirmed `F3_SCHEDULE_ENABLED` remained unset. Removed the three F3-only Actions secrets.
- Revoked the observer by removing the F3 role, inline policy, and OIDC provider. Terraform restored the operator-only state bucket policy.
- Destroyed the four workload resources and confirmed remote workload state was empty. Removed 30 state and lock object versions and delete markers, then destroyed the five bootstrap resources.
- Both buckets returned `404`, the bootstrap state was empty, and IAM listings confirmed the observer and provider were absent.

The sanitized GitHub artifacts remain attached to the runs. Raw plans, state, identifiers, and AWS responses were kept outside the repository.
