#!/usr/bin/env bash
# Exercise the report and process exit status with synthetic plan JSON only.
set -euo pipefail

CHECK_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
drift=$(< "$CHECK_DIR/synthetic-drift.json")

# Derive the clean case from the same fixture. The proposed value (after)
# is already Enabled, so copy it to before and remove the observed drift.
# Use [0] here because we control the fixture's order; the detector does not.
clean=$(jq '
  del(.resource_drift)
  | .resource_changes[0].change |= (.actions = ["no-op"] | .before = .after)
' <<< "$drift")

# Read each case below as:
#   expect "description" terraform_exit detector_exit expected_JSON input_JSON [jq_edit]
# The two exits can differ: a plan can succeed but supply unusable evidence.
expect() {
  local label=$1 plan_code=$2 expected_exit=$3 expected_report=$4 input=$5 status=0 report
  # An optional jq edit changes just this case's input, not the shared fixture.
  # If the edit fails, stop rather than accidentally testing empty input.
  if [[ $# == 6 ]]; then
    input=$(jq -e "$6" <<< "$input")
  fi

  # <<< passes the plan on stdin. Capture nonzero exits with || so Bash's
  # set -e doesn't stop the suite on an expected finding or error.
  report=$(bash "$CHECK_DIR/check-drift.sh" "$plan_code" <<< "$input" 2>&1) || status=$?

  # Compare the entire report, including any diagnostic output (2>&1).
  # Leaking the fixture's private_input or bucket name must fail the test.
  if [[ $status != "$expected_exit" ]] || ! jq -es \
    --argjson code "$plan_code" --argjson expected "$expected_report" \
    'length == 1 and .[0] == ($expected + {plan_exit_code: $code})' <<< "$report" >/dev/null; then
    printf 'FAIL: %s (exit %s, report %s)\n' "$label" "$status" "$report" >&2
    return 1
  fi
  printf 'PASS: %s\n' "$label"
}

baseline='{"resource":"aws_s3_bucket_versioning.primary","result":"clean","observed":"Enabled"}'
finding='{"resource":"aws_s3_bucket_versioning.primary","result":"drift","saved":"Enabled","observed":"Suspended","proposed":"Enabled"}'
review='{"resource":"aws_s3_bucket_versioning.primary","result":"review"}'
invalid='{"result":"error","reason":"invalid_plan"}'

# Start with Terraform's three outcomes. The stale document deliberately
# tests that a failed plan can't borrow a previous run's clean result.
expect "clean versioning baseline" 0 0 "$baseline" "$clean"
expect "out-of-band suspension with in-place correction" 2 2 "$finding" "$drift"
expect "plan failure ignores stale clean JSON" 1 1 '{"result":"error","reason":"plan_failed"}' "$clean"

# These are still exit 2, but each breaks one part of the expected incident.
# The detector should ask for review rather than confirm this specific drift.
expect "a proposed correction alone does not prove drift" 2 2 "$review" "$drift" 'del(.resource_drift)'
expect "refresh did not observe a suspension" 2 2 "$review" "$drift" \
  '.resource_drift[0].change.after.versioning_configuration[0].status = "Enabled"'
expect "drift on another resource" 2 2 "$review" "$drift" \
  '.resource_drift[0].address = "aws_s3_bucket_versioning.other"'
expect "observed and proposed changes on different buckets" 2 2 "$review" "$drift" \
  '.resource_drift[0].change |= ((.before.bucket, .after.bucket) = "cgep-f3-data-other")'
expect "replacement instead of in-place correction" 2 2 "$review" "$drift" \
  '.resource_changes[0].change.actions = ["delete","create"]'
expect "unexpected additional deletion" 2 2 "$review" "$drift" \
  '.resource_changes[1].change.actions = ["delete"]'

# A clean report requires evidence that we checked the right resource and
# found the intended setting, not just that Terraform returned zero.
expect "exit zero cannot override a drift plan" 0 1 "$invalid" "$drift"
expect "unchanged but suspended is not the baseline" 0 1 "$invalid" "$clean" \
  '.resource_changes[0].change |= ((.before, .after).versioning_configuration[0].status = "Suspended")'
expect "no coverage is not clean" 0 1 "$invalid" "$clean" '.resource_changes = []'
expect "ambiguous versioning target" 0 1 "$invalid" "$clean" '.resource_changes += [.resource_changes[0]]'
expect "wrong bucket is not the F3 data target" 0 1 "$invalid" "$clean" \
  '.resource_changes[0].change |= ((.before.bucket, .after.bucket) = "state-bucket")'

# Treat a broken or incomplete evidence source as a check failure, not drift.
expect "unsupported plan format" 0 1 "$invalid" "$clean" '.format_version = "2.0"'
expect "incomplete plan" 0 1 "$invalid" "$clean" '.complete = false'
expect "errored plan" 2 1 "$invalid" "$drift" '.errored = true'
expect "missing plan" 0 1 "$invalid" ""
expect "malformed JSON" 2 1 "$invalid" "{"
expect "multiple plans" 0 1 "$invalid" "$clean $clean"
