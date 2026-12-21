# Lab F3: Remote state and drift detection as evidence

Adapted from the [community F3 guide](https://github.com/GRCEngClub/cgep-community-labs/blob/main/guides/f3_remote_state_drift_evidence.md). Can we tell the difference between someone suspending versioning outside Terraform and a developer proposing a change in code?

This [standalone Terraform root](main.tf) models one empty data bucket in `us-east-2`. It isolates the versioning exercise from the [Lab 2.3 / F1 primitive](../../primitives/compliant-s3/README.md), which uses `us-east-1`, and does not reuse F2's imports or state. The data bucket has explicit encryption, public-access blocks and the required tags. This is not a test of access logging or the entire S3 baseline.

## Phase 1 — rehearse the detector offline

From the repository root, with Bash and `jq` 1.6+:

```bash
LAB=terraform/labs/f3-remote-state-drift
bash "$LAB/checks/test-drift.sh"
bash "$LAB/checks/test-runner.sh"
```

The detector tests use [synthetic plan JSON](checks/synthetic-drift.json). The runner tests replace Terraform with a stub to check the command sequence, error handling and sanitized output. To follow one case through the code, simulate Terraform returning `2`:

```bash
# The detector prints a JSON report and separately returns an exit code.
# Save the expected nonzero exit so the next line can display it.
rc=0
bash "$LAB/checks/check-drift.sh" 2 < "$LAB/checks/synthetic-drift.json" || rc=$?
printf 'Detector exit: %s\n' "$rc"
```

Expect `result: "drift"` and exit `2`. The [filter](checks/drift.jq) reads two different comparisons for `aws_s3_bucket_versioning.primary` in a normal [Terraform plan](https://developer.hashicorp.com/terraform/internals/json-format#plan-representation):

| Plan field | Before → after | What it tells us |
| --- | --- | --- |
| `resource_drift` | Saved `Enabled` → observed `Suspended` | The refresh found a change outside Terraform. |
| `resource_changes` | Observed `Suspended` → proposed `Enabled` | Terraform proposes to restore the setting in place. It hasn't fixed anything yet. |

In the fixture, follow `Suspended` from `resource_drift[0].change.after` to `resource_changes[0].change.before`. Both describe the same moment: what Terraform saw when it checked the bucket. The second entry in `resource_changes` is the bucket itself. Its `no-op` is consistent with a versioning update because Terraform tracks the setting separately.

Now find the case called **a proposed correction alone does not prove drift** in [test-drift.sh](checks/test-drift.sh). It removes `resource_drift` but leaves the proposed fix intact. The exit code stays `2`, while the report changes from `drift` to `review`.

The [detector](checks/check-drift.sh) accepts the `terraform plan -detailed-exitcode` result and the matching `terraform show -json` document on stdin. It never invokes Terraform or AWS. A nonempty plan alone isn't proof of drift.

| Terraform exit | Report / detector exit | Interpretation |
| --- | --- | --- |
| `0` | `clean` / `0` | Versioning is enabled, all resources are unchanged and no drift was reported. |
| `2` | `drift` / `2` | Both transitions above match the same F3 data bucket, with no other proposed resource changes. |
| `2` | `review` / `2` | Other changes, such as a code-only edit or replacement. Inspect the plan separately. |
| `1` | `error` / `1` | Planning failed. Ignore any stale plan. |
| `0` or `2` | `error` / `1` | Unusable input, missing target, or evidence inconsistent with a clean result. |

### Validate both Terraform roots without AWS

Use Terraform 1.10+ and a local provider mirror containing `hashicorp/aws` 5.x for your platform. Set `PROVIDER_MIRROR` to the absolute directory **containing** `registry.terraform.io` (for example, another initialized workspace's `.terraform/providers`). `-plugin-dir` prevents registry downloads; `-backend=false` alone does not.

```bash
export CHECKPOINT_DISABLE=1
terraform -chdir="$LAB" fmt -check -recursive
(
  set -e
  for root in "$LAB" "$LAB/state-backend"; do
    terraform -chdir="$root" init -backend=false -input=false -plugin-dir="${PROVIDER_MIRROR:?Set the local provider mirror first}" -no-color
    terraform -chdir="$root" validate -no-color
    terraform -chdir="$root" test -no-color
  done
)
```

Expect two [workload tests](tests/workload.tftest.hcl) and four [backend tests](state-backend/tests/backend.tftest.hcl) to pass. All six use a mocked provider and plan only. They do **not** verify AWS identity, live settings, locking or migration. Stop here for an offline run.

## Phase 2 — move the workload's state, not its resources

The [bootstrap root](state-backend/main.tf) creates the **state bucket**. Its own state stays local so it can manage that bucket even after the workload is gone. The **data bucket** starts under local management too. Adding [backend.tf](backend.tf) to the workload later is the only configuration change required for migration.

See the [live migration results](../../../evidence/lab-f3/summary.md). If resuming that run, use the existing private directories. The steps below describe a fresh deployment, not how to repeat a completed migration.

### 1. Verify the sandbox and prepare a private run directory

Use a fresh Bash session at the repository root, Terraform 1.10+, AWS CLI v2, `openssl`, `jq` and Conftest. Use only a disposable sandbox, with an assumed role and temporary credentials. Find the expected account ID independently in the console. Keep credentials in memory, and keep state, saved plans, JSON, logs and backend inputs out of Git.

```bash
set +x
set -euo pipefail
umask 077
LAB=terraform/labs/f3-remote-state-drift
export AWS_REGION=us-east-2 AWS_PAGER=''
export TF_VAR_sandbox_account_id='<12-digit sandbox account ID>'
session_env=$(aws configure export-credentials --profile cgep-sandbox --format env)
test -n "$session_env"
eval "$session_env"
unset session_env
test -n "${AWS_SESSION_TOKEN:-}"

# Use the exported credentials for both the CLI and Terraform.
caller=$(aws sts get-caller-identity --output json)
role=$(jq -er --arg id "$TF_VAR_sandbox_account_id" '
  select(.Account == $id and (.Arn | startswith("arn:aws:sts::" + $id + ":assumed-role/")))
  | .Arn | split("/")[1]' <<< "$caller")
# The IAM role ARN includes the path, which the STS session ARN omits.
operator=$(aws iam get-role --role-name "$role" --query Role.Arn --output text)
```

Confirm the operator is the intended role. **Only for a new run**, create the directories below. Save the printed path privately. To resume, repeat the identity check, set `RUN_DIR` to the existing directory, `B="$RUN_DIR/state-backend"` and `W="$RUN_DIR/workload"`. Read the bucket names with `terraform output` as below. Reuse the existing inputs, state and provider versions instead of creating a second stack.

```bash
RUN_DIR=$(mktemp -d "$HOME/cgep-f3.XXXXXX")
printf 'Keep this directory until cleanup: %s\n' "$RUN_DIR"
B="$RUN_DIR/state-backend"
W="$RUN_DIR/workload"
mkdir "$B" "$W"
cp "$LAB/state-backend/"*.tf "$B/"  # GitHub access defaults to off.
cp "$LAB/main.tf" "$W/"   # Deliberately omit backend.tf for now.
jq -n --arg role "$operator" --arg name "cgep-f3-state-$(openssl rand -hex 8)" \
  '{operator_role_arn:$role, state_bucket_name:$name}' > "$B/terraform.tfvars.json"
```

### 2. Review and deploy the two local-state plans

The commands below use the local provider mirror from Phase 1. For each root, the policy gate reads `tfplan` and writes its raw results to the private directory. It checks encryption, public access and tags, not the entire backend policy.

```bash
for root in "$B" "$W"; do
  terraform -chdir="$root" init -input=false -plugin-dir="$PROVIDER_MIRROR"
  terraform -chdir="$root" validate
  terraform -chdir="$root" plan -input=false -out=tfplan
  bash scripts/policy-gate.sh --workspace "$root" --evidence-dir "$root/gate"
done

jq -er '.resource_changes[] | select(.address == "aws_s3_bucket_policy.state").change.after.policy' \
  "$B/plan.json" > "$B/bucket-policy.json"
aws accessanalyzer validate-policy --policy-type RESOURCE_POLICY \
  --validate-policy-resource-type AWS::S3::Bucket \
  --policy-document "file://$B/bucket-policy.json" --output json | jq -e '.findings == []'
```

**Review before applying.** Expect only five additions for the backend and four for the workload. Stop on unexpected changes or policy findings. Check that the policy denies non-TLS requests and denies object access to principals other than the verified operator. It grants no permissions. The future GitHub Actions role is **not** authorized yet.

Applying a saved plan does not prompt again. After review:

```bash
terraform -chdir="$B" apply -input=false tfplan
STATE_BUCKET=$(terraform -chdir="$B" output -raw state_bucket_name)
test "$STATE_BUCKET" = "$(jq -r .state_bucket_name "$B/terraform.tfvars.json")"
terraform -chdir="$W" apply -input=false tfplan
DATA_BUCKET=$(terraform -chdir="$W" output -raw bucket_name)
test "$STATE_BUCKET" != "$DATA_BUCKET"

for bucket in "$STATE_BUCKET" "$DATA_BUCKET"; do
  for op in get-bucket-location get-bucket-versioning get-public-access-block get-bucket-encryption; do
    aws s3api "$op" --bucket "$bucket" --expected-bucket-owner "$TF_VAR_sandbox_account_id"
  done
done
aws s3api get-bucket-policy-status --bucket "$STATE_BUCKET" \
  --expected-bucket-owner "$TF_VAR_sandbox_account_id"
```

Verify `us-east-2`, versioning `Enabled`, all four public-access blocks, `AES256` encryption and `IsPublic: false` for the state policy. [AWS recommends waiting 15 minutes](https://docs.aws.amazon.com/AmazonS3/latest/userguide/manage-versioning-examples.html) after first enabling versioning before writing objects. Use that interval to check the local baseline.

### 3. Establish a trustworthy local baseline

```bash
terraform -chdir="$W" plan -input=false -detailed-exitcode -out=baseline.tfplan
terraform -chdir="$W" show -json baseline.tfplan | bash "$LAB/checks/check-drift.sh" 0
```

Both commands must succeed. With `set -e`, a nonzero plan exit stops the shell before the detector. Don't reuse a stale plan. Even with exit `0`, the first refresh can report differences in `resource_drift` with no proposed actions. For example, the bucket's initial snapshot can predate the separate versioning resource, or an unset bucket-key flag can read back as `false` under SSE-S3.

If this happens **immediately after creation**, inspect `terraform -chdir="$W" plan -refresh-only -out=initial-refresh.tfplan` privately. Compare every difference to the approved plan and AWS responses. Only if they agree and no resource actions are proposed, record the observed values with `terraform -chdir="$W" apply initial-refresh.tfplan` and rerun the baseline. The same check applies to `"$B"`. Never use a refresh-only apply to clear unexplained changes or to repair a suspended bucket.

### 4. Migrate once, then verify independently

Keep other writers out of the workspace. After the propagation interval, check that the destination is unused, **including old versions and delete markers**. The backend and provider perform separate account checks. Neither needs credentials in a file.

```bash
aws s3api list-object-versions --bucket "$STATE_BUCKET" \
  --expected-bucket-owner "$TF_VAR_sandbox_account_id" --output json \
  | jq -e '((.Versions // []) + (.DeleteMarkers // [])) == []'
terraform -chdir="$W" state list > "$W/before-addresses.txt"
cat "$W/before-addresses.txt"
terraform -chdir="$W" state pull > "$W/local-baseline.tfstate"
test ! -e "$W/backend.tf"
jq -rn --arg bucket "$STATE_BUCKET" --arg id "$TF_VAR_sandbox_account_id" \
  '"bucket = \($bucket|tojson)\nallowed_account_ids = \([$id]|tojson)"' > "$RUN_DIR/backend.hcl"
```

Check that the four addresses are the primary bucket, its versioning, encryption and public-access block. Only then switch the backend:

```bash
cp "$LAB/backend.tf" "$W/"
terraform -chdir="$W" init -migrate-state -backend-config="$RUN_DIR/backend.hcl" \
  -plugin-dir="$PROVIDER_MIRROR"
```

Confirm only the expected local-to-S3 copy. Stop if Terraform proposes overwriting existing state. If interrupted, check both copies before taking another action. Don't force a copy or start with an empty state.

```bash
terraform -chdir="$W" state list > "$W/after-addresses.txt"
diff -u "$W/before-addresses.txt" "$W/after-addresses.txt"
terraform -chdir="$W" state pull > "$W/remote.tfstate"
# A matching address list alone wouldn't catch a different underlying bucket.
# A new backend can start a new state history. Compare everything except
# the two history fields, including resource IDs, attributes and outputs.
jq -es 'length == 2 and (.[0].resources | length == 4) and
  (.[0] | del(.lineage, .serial)) == (.[1] | del(.lineage, .serial))' \
  "$W/local-baseline.tfstate" "$W/remote.tfstate"

# Independently check that Terraform read this exact S3 object, including
# the remote lineage and serial. Keep both copies private.
key=lab-f3/compliant-s3/terraform.tfstate
aws s3api get-object --bucket "$STATE_BUCKET" --key "$key" \
  --expected-bucket-owner "$TF_VAR_sandbox_account_id" \
  "$W/remote-object.tfstate" > "$W/get-object.json"
jq -es 'length == 2 and .[0] == .[1]' "$W/remote.tfstate" "$W/remote-object.tfstate"

terraform -chdir="$W" plan -input=false -detailed-exitcode -out=remote.tfplan
terraform -chdir="$W" show -json remote.tfplan | bash "$LAB/checks/check-drift.sh" 0

aws s3api head-object --bucket "$STATE_BUCKET" --key "$key" \
  --expected-bucket-owner "$TF_VAR_sandbox_account_id" --output json \
  | jq -e '.ServerSideEncryption == "AES256" and .ContentLength > 0 and (.VersionId != null and .VersionId != "null")'
aws s3api list-object-versions --bucket "$STATE_BUCKET" --prefix "$key.tflock" \
  --expected-bucket-owner "$TF_VAR_sandbox_account_id" --output json \
  | jq -e --arg lock "$key.tflock" 'any(.Versions[]?; .Key == $lock)
      and any(.DeleteMarkers[]?; .Key == $lock and .IsLatest)'
```

Expect four unchanged addresses, both state comparisons to return `true`, plan exit `0`, a `clean` detector report and two `true` S3 checks. A historical `.tflock` version and a current delete marker show lock creation and release. They aren't a test of simultaneous writers. After migration, use only fresh plans from the S3-backed workload, never the saved local plans.

**Phase 2 checkpoint:** keep the private run directory. Never suspend versioning on the state bucket. S3 requests and retained versions incur charges. At cleanup, stop any scheduled checks, destroy the workload using remote state, then empty all versions and delete markers from the verified backend and destroy the bootstrap last.

The S3 lock history proves nothing about *who* accessed the state. For a persistent backend, enable S3 server access logging to a separate encrypted destination, CloudTrail data events for the state prefix and CloudWatch request metrics. Budget for the extra requests and logs; this temporary lab doesn't provision those services.

## Phase 3 — introduce and detect one live change

Use the existing Phase 2 run directory, not a new deployment. Repeat the [identity check](#1-verify-the-sandbox-and-prepare-a-private-run-directory) in a fresh Bash shell, then restore `RUN_DIR`, `W` and `B`. Keep other writers out of the lab. If the data bucket is already `Suspended`, skip the mutation and use the detection step only.

### Check the target and capture a clean plan

```bash
P=$(mktemp -d "$RUN_DIR/phase3.XXXXXX")
DATA_BUCKET=$(terraform -chdir="$W" output -raw bucket_name)
STATE_BUCKET=$(terraform -chdir="$B" output -raw state_bucket_name)
[[ $DATA_BUCKET == cgep-f3-data-?* && $STATE_BUCKET == cgep-f3-state-?* ]]
test "$DATA_BUCKET" != "$STATE_BUCKET"
test "$DATA_BUCKET" = "$(jq -er .outputs.bucket_name.value "$W/local-baseline.tfstate")"
test "$STATE_BUCKET" = "$(jq -er .backend.config.bucket "$W/.terraform/terraform.tfstate")"
test "$(terraform -chdir="$W" workspace show)" = default
owner=(--expected-bucket-owner "$TF_VAR_sandbox_account_id" --output json)

terraform -chdir="$W" state pull > "$P/before.tfstate"
terraform -chdir="$W" plan -input=false -detailed-exitcode -out="$P/clean.tfplan"
terraform -chdir="$W" show -json "$P/clean.tfplan" > "$P/clean.json"
bash "$LAB/checks/check-drift.sh" 0 < "$P/clean.json" | tee "$P/clean-report.json"
```

### Suspend versioning on the empty data bucket only

The following block changes AWS. Continue only after a `clean` report. Check all versions and delete markers, not just the current objects. Don't upload data while versioning is suspended.

```bash
set -euo pipefail
for bucket in "$STATE_BUCKET" "$DATA_BUCKET"; do
  aws s3api get-bucket-versioning --bucket "$bucket" "${owner[@]}" | jq -e '.Status == "Enabled"'
done
aws s3api list-object-versions --bucket "$DATA_BUCKET" "${owner[@]}" \
  | jq -e '((.Versions // []) + (.DeleteMarkers // [])) == []'
[[ $DATA_BUCKET == cgep-f3-data-?* && $DATA_BUCKET != "$STATE_BUCKET" ]]
aws s3api put-bucket-versioning --bucket "$DATA_BUCKET" "${owner[@]}" \
  --versioning-configuration Status=Suspended
aws s3api get-bucket-versioning --bucket "$DATA_BUCKET" "${owner[@]}" | jq -e '.Status == "Suspended"'
aws s3api get-bucket-versioning --bucket "$STATE_BUCKET" "${owner[@]}" | jq -e '.Status == "Enabled"'
```

### Detect without applying

Reuse `P` from the clean run. For a detection-only rerun, set `P` to a new private directory under `RUN_DIR` and capture `before.tfstate` with `terraform state pull` first. Keep the deployed code and inputs unchanged.

```bash
plan_rc=0
terraform -chdir="$W" plan -input=false -detailed-exitcode -out="$P/drift.tfplan" || plan_rc=$?
printf 'Terraform exit: %s\n' "$plan_rc"
test "$plan_rc" = 2  # Stop on an error or an unexpected clean plan.
terraform -chdir="$W" show -json "$P/drift.tfplan" > "$P/drift.json"
detector_rc=0
bash "$LAB/checks/check-drift.sh" "$plan_rc" < "$P/drift.json" > "$P/drift-report.json" || detector_rc=$?
test "$detector_rc" = 2
jq -e 'select(.result == "drift")' "$P/drift-report.json"

# Planning refreshes Terraform's view of AWS, not its saved baseline.
terraform -chdir="$W" state pull > "$P/after.tfstate"
jq -es 'length == 2 and .[0] == .[1]' "$P/before.tfstate" "$P/after.tfstate"
```

Expect **0 to add, 1 to change, 0 to destroy**. The provider can report the suspension on both the bucket and the separate versioning resource, but only `aws_s3_bucket_versioning.primary` should need an update. Compare the [sanitized live reports](../../../evidence/lab-f3/phase3.json) and record observations in the [evidence template](evidence-template.md).

**Phase 3 checkpoint:** neither a normal apply nor a refresh-only apply belongs in detection. The former would repair the setting; the latter would record the suspension in state and change the next check's evidence. Leave the data bucket empty for the automation exercise and exit the credential shell.

## Phase 4 — automate the same check

The [GitHub Actions workflow](../../../.github/workflows/drift-detection.yml) runs the [same Bash runner](checks/run-drift.sh) as the local rehearsal. The runner copies only the workload configuration into a temporary directory. It reads remote state and refreshes S3 settings, but never applies changes. Only the observer uses `-lock=false` because its role cannot write `.tflock`. Avoid running it during an apply; the workflow's concurrency group serializes checks, not operator sessions.

### Rehearse locally against the existing sandbox

Repeat the Phase 2 identity check and restore `B` and `W`. Confirm you are still using the migrated backend. This checks the runner with the **operator's** credentials, not GitHub's identity.

```bash
export F3_STATE_BUCKET
F3_STATE_BUCKET=$(terraform -chdir="$B" output -raw state_bucket_name)
test "$F3_STATE_BUCKET" = "$(jq -er .backend.config.bucket "$W/.terraform/terraform.tfstate")"
rc=0
bash "$LAB/checks/run-drift.sh" || rc=$?
printf 'Runner exit: %s\n' "$rc"
```

Expect exit `2` and `result: "drift"` while the suspension is live. `review` also exits `2`, but needs investigation. An initialization, planning or decoding failure exits `1`. Only a verified clean baseline exits `0`.

### Prepare GitHub access separately from the workload

The [OIDC configuration](state-backend/github.tf) is opt-in. It uses this repository's immutable subject, `main`, the workflow name and the STS audience. Check the subject prefix with `gh api repos/lkinkaid/cgep-labs/actions/oidc/customization/sub`. Stop if it differs or if the account already has a GitHub OIDC provider not managed by this root. Do not import or replace a shared provider as part of this exercise.

In the **existing bootstrap** directory, refresh the configuration files without replacing its local state or private variables. Save the opt-in input there so a later plan doesn't unintentionally remove the observer. Do not use the workload directory for these commands.

```bash
test -s "$B/terraform.tfstate"
test "$operator" = "$(jq -er .operator_role_arn "$B/terraform.tfvars.json")"
DATA_BUCKET=$(terraform -chdir="$W" output -raw bucket_name)
test "$DATA_BUCKET" = "$(jq -er .outputs.bucket_name.value "$W/local-baseline.tfstate")"
cp "$LAB/state-backend/"*.tf "$B/"
jq -n --arg bucket "$DATA_BUCKET" '{drift_data_bucket:$bucket}' > "$B/observer.auto.tfvars.json"
terraform -chdir="$B" plan -input=false -out=observer.tfplan
terraform -chdir="$B" show -json observer.tfplan > "$B/observer.json"
```

Expect three additions (OIDC provider, role and inline policy), one in-place state bucket policy update and **no deletions**. The bucket policy needs an exception for this role because its existing explicit deny overrides IAM allows. The role can read the current state object and inspect the data bucket, not change versioning, write state or read data objects.

Validate the exact rendered policies before approving the plan:

```bash
validate_policy() {
  local type=$1 attribute=$2
  shift 2
  jq -er --arg type "$type" --arg attr "$attribute" \
    '.resource_changes[] | select(.type == $type).change.after[$attr]' \
    "$B/observer.json" > "$B/$type.json"
  aws accessanalyzer validate-policy --policy-document "file://$B/$type.json" \
    --output json "$@" | jq '.findings'
}
validate_policy aws_iam_role assume_role_policy --policy-type RESOURCE_POLICY \
  --validate-policy-resource-type AWS::IAM::AssumeRolePolicyDocument
validate_policy aws_iam_role_policy policy --policy-type IDENTITY_POLICY
validate_policy aws_s3_bucket_policy policy --policy-type RESOURCE_POLICY \
  --validate-policy-resource-type AWS::S3::Bucket
```

### Activation and evidence

1. Review the findings and the saved plan. After approval, `terraform -chdir="$B" apply observer.tfplan` enables the observer. It does not repair the data bucket. Treat state read access as sensitive.
2. In GitHub Actions repository **secrets**, set `F3_AWS_ROLE_ARN` from the bootstrap's `drift_role_arn` output, `F3_STATE_BUCKET` from `state_bucket_name`, and `F3_SANDBOX_ACCOUNT_ID` from the verified account ID. Don't store AWS keys or change the existing `grc-gate` settings.
3. GitHub requires the workflow on the [default branch](https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows#workflow_dispatch). Once published, use **Actions → f3-drift-detection → Run workflow** on `main`. A failed run alone is insufficient: check `drift-evidence-<run ID>-<attempt>/f3-evidence.json` for `detector.result: "drift"`, the expected transition, revision, UTC timestamp and control IDs. An authentication error isn't a drift finding.
4. Only after verifying the manual run, set the repository **variable** `F3_SCHEDULE_ENABLED` to `true` for daily checks at 06:17 UTC. Leave it unset or `false` otherwise. Keep raw state and plans out of artifacts and logs.

Stop before remediation. After a separately reviewed correction, rerun the workflow to collect the clean result. If the detector rejects a no-change plan after the fix, inspect the refresh differences and confirm them against AWS before recording them with a reviewed refresh-only apply.

## Phase 6 — clean up after collecting evidence

Download both sanitized artifacts before teardown. Disable the workflow and confirm no runs are active. Remove only the F3 Actions secrets and leave the schedule flag unset. If repeating the lab, explicitly re-enable the workflow after recreating its sandbox access.

Use the bootstrap root to remove the observer. Move its private `observer.auto.tfvars.json` out of that root (or override the input with JSON `null` via a private variable file), then review the plan: only the F3 IAM resources should be deleted, with an in-place update restoring the operator-only bucket policy. Verify that the provider isn't shared before removing it.

Review and apply the workload destroy plan while remote state is available. Confirm the workload state is empty. In the verified state bucket, remove all versions and delete markers for the state and lock keys, stopping if you find unexpected keys. Destroy the bootstrap last and verify both buckets and the F3 IAM resources are gone. See the [observed results](../../../evidence/lab-f3/summary.md#phase-6--teardown).
