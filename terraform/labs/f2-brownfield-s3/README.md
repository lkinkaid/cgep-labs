# Lab F2: Adopt an existing S3 bucket

Adapted from the [community F2 guide](https://github.com/GRCEngClub/cgep-community-labs/blob/main/guides/f2_brownfield_terraform_import.md). The goal is to show two separate changes: **first take ownership without modifying the bucket**, then **remediate it in a reviewed plan** and prove that the sample object survived.

Unlike the upstream example, this lab leaves the fixture's default S3 encryption and public-access blocks on. The initial policy failures show that Terraform doesn't manage those settings yet, not that the bucket is currently public or unencrypted.

| File | Role |
| --- | --- |
| `main.tf`, `import.tf` | AWS account guard, lab inputs, and the import declaration |
| `bucket.tf` | Minimal adoption configuration |
| `remediation/` | Replacement `bucket.tf` and extra imports, copied into the **same** run directory only after proving a no-op |
| `checks/` | Read-only identity probe, saved-plan checks, and synthetic tests |

Both stages keep the bucket at `aws_s3_bucket.imported`. The AWS Rego rules look for root resources, so this lab reuses the shared `policies/` and `scripts/policy-gate.sh` rather than copying either. The gate writes results to the private run directory.

## Check the workspace offline

From the repository root, check the starter without an AWS login:

```bash
terraform -chdir=terraform/labs/f2-brownfield-s3 fmt -check -recursive
terraform -chdir=terraform/labs/f2-brownfield-s3 init -backend=false -input=false
terraform -chdir=terraform/labs/f2-brownfield-s3 validate
bash terraform/labs/f2-brownfield-s3/checks/test-plan.sh
```

Provider installation needs registry access. The saved-plan checks run against synthetic JSON and do not perform an AWS import or verify live S3 settings.

## 1. Verify the sandbox without creating anything

From the repository root, open a fresh `bash` shell for the live lab so temporary credentials stay in that session. You need Terraform 1.6+, AWS CLI v2, Conftest 0.50+, `jq`, and `openssl`. Use a non-root `cgep-sandbox` profile with temporary credentials and permissions to manage the lab buckets and objects. Use only a disposable account and synthetic data. GitHub OIDC and the evidence vault aren't needed.

F2 uses `us-east-2` for both the CLI-created fixture and the Terraform-managed log bucket. This keeps the lab in the same region we plan to use for later AWS labs.

Get the account ID from the new sandbox's AWS console, not from the CLI session you're about to test:

```bash
export AWS_PROFILE=cgep-sandbox AWS_REGION=us-east-2
export TF_VAR_sandbox_account_id='<12-digit sandbox account ID>'

aws sts get-caller-identity --profile "$AWS_PROFILE"
```

Confirm `Account` matches the intended sandbox and the ARN is not root. The AWS CLI can use its `aws login` session directly, but the AWS provider used by F2 may not read it. Pass the CLI's temporary credentials to Terraform through the shell environment, not a file. Don't echo the export or run this with shell tracing enabled.

```bash
set +x
session_env=$(aws configure export-credentials --profile "$AWS_PROFILE" --format env) || exit 1
[[ -n "$session_env" ]] || exit 1
eval "$session_env" || exit 1
unset session_env
```

Set up a private run directory and confirm the Terraform provider sees the same account. The probe only reads the caller identity; there are no AWS resource or import declarations in this directory yet.

```bash
umask 077
LAB=terraform/labs/f2-brownfield-s3
RUN_DIR=$(mktemp -d "$HOME/cgep-f2.XXXXXX")
BUCKET="cgep-f2-$(openssl rand -hex 8)"
export TF_VAR_imported_bucket_name="$BUCKET"
cp "$LAB/main.tf" "$LAB/checks/identity.tf" "$RUN_DIR/"
printf 'id,status\n1,synthetic\n' > "$RUN_DIR/sample.csv"
printf 'Run directory: %s\nBucket: %s\n' "$RUN_DIR" "$BUCKET"

terraform -chdir="$RUN_DIR" init -input=false
terraform -chdir="$RUN_DIR" plan -input=false
```

Stop unless `caller_account` matches the sandbox ID. Do not apply this plan. You can pause here without creating any AWS resources. If your session expires, repeat the credential export and account verification in your lab shell; reuse the same run directory and bucket name rather than starting over.

## 2. Create a fixture and prove a no-change adoption

The next block creates the bucket and uploads the synthetic file. Run it only when you're ready to use AWS. It rechecks the account and non-root identity before creating anything.

```bash
(
  set -euo pipefail
  aws sts get-caller-identity --profile "$AWS_PROFILE" \
    | jq -e --arg account "$TF_VAR_sandbox_account_id" \
      '.Account == $account and (.Arn | endswith(":root") | not)' >/dev/null
  # Outside us-east-1, S3 requires the bucket's location constraint as well as the CLI region.
  aws s3api create-bucket --profile "$AWS_PROFILE" --bucket "$BUCKET" \
    --region "$AWS_REGION" --create-bucket-configuration "LocationConstraint=$AWS_REGION"
  aws s3api put-object --profile "$AWS_PROFILE" --bucket "$BUCKET" \
    --expected-bucket-owner "$TF_VAR_sandbox_account_id" \
    --key sample.csv --body "$RUN_DIR/sample.csv"
)
```

Stop if the block fails. Save the printed bucket name and run directory so you can resume or clean up. Don't use an existing bucket or remove its protections to make the demonstration fail.

Set the identity probe aside and add the import declaration. The private directory doesn't have a bucket resource block yet, so Terraform can generate one:

```bash
mv "$RUN_DIR/identity.tf" "$RUN_DIR/identity.tf.txt"
cp "$LAB/import.tf" "$RUN_DIR/import.tf"
terraform -chdir="$RUN_DIR" plan -input=false -generate-config-out=generated.tf
```

Read `generated.tf` as a snapshot of provider settings, not as the config to keep. Provider versions can include attributes that require cleanup. After reviewing it, move it out of Terraform's `.tf` search and use the lab's hand-written declaration:

```bash
mv "$RUN_DIR/generated.tf" "$RUN_DIR/generated.tf.txt"
cp "$LAB/bucket.tf" "$RUN_DIR/bucket.tf"

terraform -chdir="$RUN_DIR" plan -input=false -out=tfplan
terraform -chdir="$RUN_DIR" show -json tfplan \
  | jq -e --arg phase adoption --arg bucket "$BUCKET" -f "$LAB/checks/plan.jq"
```

**First live checkpoint: stop here to review.** The plan must say `1 to import, 0 to add, 0 to change, 0 to destroy`, and the plan check must print `true`. Applying a saved plan does not ask for confirmation. Once you've reviewed it, apply only that plan, then check ownership and prove the next plan is a no-op:

```bash
terraform -chdir="$RUN_DIR" apply -input=false tfplan
terraform -chdir="$RUN_DIR" state list
terraform -chdir="$RUN_DIR" plan -input=false -detailed-exitcode -out=tfplan
```

Expected: state lists `aws_s3_bucket.imported`, and the last command reports no changes and exits `0`. Keep that fresh post-import plan for the baseline check:

```bash
./scripts/policy-gate.sh --workspace "$RUN_DIR" --evidence-dir "$RUN_DIR/evidence/before"
jq -r '.[][] | .failures[]?.msg' "$RUN_DIR/evidence/before/conftest-results.json"
```

The gate should exit `1` with findings for SC-28 (no managed encryption configuration), AC-3 (no managed public-access block), and CM-6 (missing required tags). An authentication or tooling error is **not** the expected failure. This plan can be both a Terraform no-op and a policy failure: matching current infrastructure doesn't prove the baseline is managed.

## 3. Remediate without replacing the bucket

Keep the same run directory and state. Replace only `bucket.tf`, and add the two imports for the protections AWS already installed:

```bash
cp "$LAB/remediation/bucket.tf" "$RUN_DIR/bucket.tf"
cp "$LAB/remediation/imports.tf" "$RUN_DIR/remediation-imports.tf"

terraform -chdir="$RUN_DIR" validate
terraform -chdir="$RUN_DIR" plan -input=false -out=tfplan
terraform -chdir="$RUN_DIR" show -json tfplan \
  | jq -e --arg phase remediation --arg bucket "$BUCKET" -f "$LAB/checks/plan.jq" \
  && ./scripts/policy-gate.sh --workspace "$RUN_DIR" --evidence-dir "$RUN_DIR/evidence/proposed"
```

The plan check requires the source bucket to stay at the same name and address and rejects any delete or replacement. Review the full plan anyway. Expect imports for the existing SSE-S3 and public-access settings, an in-place tag update, versioning, and a new dedicated log bucket and logging configuration. Stop if a protection would be weakened or Conftest doesn't pass. The gate checks SC-28, AC-3, and CM-6; it doesn't verify the versioning or access logging configuration.

Apply only the reviewed plan. Then verify the live settings and confirm the sample is byte-for-byte unchanged:

```bash
terraform -chdir="$RUN_DIR" apply -input=false tfplan
terraform -chdir="$RUN_DIR" plan -input=false -detailed-exitcode -out=tfplan
./scripts/policy-gate.sh --workspace "$RUN_DIR" --evidence-dir "$RUN_DIR/evidence/after"

LOG_BUCKET=$(terraform -chdir="$RUN_DIR" output -raw log_bucket_name)
for operation in get-bucket-encryption get-public-access-block get-bucket-tagging get-bucket-versioning get-bucket-logging; do
  aws s3api "$operation" --profile "$AWS_PROFILE" --bucket "$BUCKET" \
    --expected-bucket-owner "$TF_VAR_sandbox_account_id"
done
aws s3api get-object --profile "$AWS_PROFILE" --bucket "$BUCKET" \
  --expected-bucket-owner "$TF_VAR_sandbox_account_id" --key sample.csv "$RUN_DIR/downloaded.csv"
cmp "$RUN_DIR/sample.csv" "$RUN_DIR/downloaded.csv"
```

Expected: no post-apply changes, a passing gate, AES256 encryption, all four public-access flags on, four required tags, versioning enabled, and logging to `$LOG_BUCKET` under `access-logs/`. `cmp` exits `0` if the bytes match. The logging API read verifies configuration, not delivery; S3 access logs can arrive later.

## 4. Save evidence and clean up

- Use the [evidence summary template](evidence-template.md) to record what you observed. Review anything shared under `evidence/lab-f2/` for account IDs, real bucket names, local paths, or sensitive values. Keep raw state, plans, generated configuration, and downloaded objects in the private run directory.
- Recheck the account and bucket names before cleanup. For a fully applied lab, empty **only** the two F2 buckets in the S3 console, including versions and delete markers. Generate a destroy plan with `terraform -chdir="$RUN_DIR" plan -destroy -input=false -out=cleanup.tfplan`. Review the resource addresses and bucket names before applying that saved plan with `terraform -chdir="$RUN_DIR" apply -input=false cleanup.tfplan`. If new access logs arrive during cleanup, empty the log bucket again and replan.
- If you stopped after creating the fixture but before applying the import, Terraform doesn't own it. Empty and delete that fixture bucket from the console instead. If you stopped after adoption or partway through remediation, compare `terraform -chdir="$RUN_DIR" state list` with the sandbox console before cleaning up. Review the destroy plan for resources in state and check the console for any lab resources the plan doesn't cover. Keep the run directory until you confirm all lab resources are gone.
- Exit the lab Bash shell when finished to discard the exported credentials.
