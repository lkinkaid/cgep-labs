#!/usr/bin/env bash
# Run the same read-only check locally and on GitHub. Only the sanitized
# detector result goes to stdout; Terraform can include identifiers in errors.
set -euo pipefail
umask 077
checks=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

fail() {
  printf '{"result":"error","reason":"%s"}\n' "$1"
  exit 1
}

[[ ${F3_STATE_BUCKET:-} =~ ^cgep-f3-state-[0-9a-f]{16}$ ]] || fail invalid_backend
[[ ${TF_VAR_sandbox_account_id:-} =~ ^[0-9]{12}$ ]] || fail invalid_account

# Start from the checked-out workload, never a developer's initialized
# directory, old saved plan, variable files or local bootstrap state.
work=$(mktemp -d "${TMPDIR:-/tmp}/f3-drift.XXXXXXXX") || fail temp_dir_failed
trap 'rm -rf -- "$work"' EXIT
cp "$checks/../main.tf" "$checks/../backend.tf" "$work/"
export TF_DATA_DIR="$work/.terraform" TF_WORKSPACE=default TF_IN_AUTOMATION=1

# The backend authenticates before the provider's allowed_account_ids check.
terraform -chdir="$work" init -input=false -no-color \
  -backend-config="bucket=$F3_STATE_BUCKET" \
  -backend-config="allowed_account_ids=[\"$TF_VAR_sandbox_account_id\"]" \
  > "$work/init.log" 2>&1 || fail init_failed

# Only this observer skips locking. The role cannot write state or a lock.
# Operators still use native locking for migration, plans and applies.
rc=0
terraform -chdir="$work" plan -input=false -no-color -lock=false \
  -detailed-exitcode -out=drift.tfplan > "$work/plan.log" 2>&1 || rc=$?
case "$rc" in
  0|2) terraform -chdir="$work" show -json drift.tfplan \
         > "$work/plan.json" 2> "$work/show.log" || fail show_failed ;;
  1)   bash "$checks/check-drift.sh" 1 </dev/null; exit 1 ;;
  *)   fail unexpected_plan_exit ;;
esac

# Keep the detector's nonzero status: drift and unclassified changes both
# need attention, while a broken plan must never look like a clean check.
bash "$checks/check-drift.sh" "$rc" < "$work/plan.json"
