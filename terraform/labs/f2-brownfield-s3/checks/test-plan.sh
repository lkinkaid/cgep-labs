#!/usr/bin/env bash
# Exercise the same jq filter used on a saved plan, without calling Terraform or AWS.
set -euo pipefail

CHECK_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
BUCKET=cgep-f2-0123456789abcdef

adoption=$(cat <<'JSON'
{
  "resource_changes": [{
    "address": "aws_s3_bucket.imported",
    "change": {
      "actions": ["no-op"],
      "importing": {"id": "cgep-f2-0123456789abcdef"},
      "before": {"bucket": "cgep-f2-0123456789abcdef"},
      "after": {"bucket": "cgep-f2-0123456789abcdef"}
    }
  }]
}
JSON
)

remediation=$(jq '
  .resource_changes[0].change |= (del(.importing) | .actions = ["update"])
  | .resource_changes += [{
      address: "aws_s3_bucket.log",
      change: {actions: ["create"]}
    }]
' <<< "$adoption")

expect() {
  local label=$1 phase=$2 expected=$3 plan=$4 status=0
  jq -e --arg phase "$phase" --arg bucket "$BUCKET" \
    -f "$CHECK_DIR/plan.jq" <<< "$plan" >/dev/null || status=$?
  # jq returns 1 for false. A parse error is not a successful rejection.
  if [[ $status != "$expected" ]]; then
    printf 'FAIL: %s (expected %s, got %s)\n' "$label" "$expected" "$status" >&2
    return 1
  fi
  printf 'PASS: %s\n' "$label"
}

expect "adopt the expected bucket without changes" adoption 0 "$adoption"
expect "reject an import for the wrong bucket" adoption 1 \
  "$(jq '.resource_changes[0].change.importing.id = "wrong-bucket"' <<< "$adoption")"
expect "reject import with a simultaneous update" adoption 1 \
  "$(jq '.resource_changes[0].change.actions = ["update"]' <<< "$adoption")"
expect "reject an import bundled with another resource" adoption 1 \
  "$(jq '.resource_changes += [{address: "aws_s3_bucket.log", change: {actions: ["create"]}}]' <<< "$adoption")"
expect "reject a plan with no import" adoption 1 \
  "$(jq 'del(.resource_changes[0].change.importing)' <<< "$adoption")"

expect "remediate in place and add a log bucket" remediation 0 "$remediation"
expect "accept an already remediated, unchanged source" remediation 0 \
  "$(jq '.resource_changes[0].change.actions = ["no-op"]' <<< "$remediation")"
expect "reject replacement of the source" remediation 1 \
  "$(jq '.resource_changes[0].change.actions = ["delete", "create"]' <<< "$remediation")"
expect "reject a plan that would recreate a missing source" remediation 1 \
  "$(jq '.resource_changes[0].change |= (.actions = ["create"] | .before = null)' <<< "$remediation")"
expect "reject deletion of another resource" remediation 1 \
  "$(jq '.resource_changes[1].change.actions = ["delete"]' <<< "$remediation")"
expect "reject remediation before the source has been imported" remediation 1 \
  "$(jq --arg bucket "$BUCKET" '.resource_changes[0].change.importing = {id: $bucket}' <<< "$remediation")"
expect "reject a plan with no source bucket" remediation 1 \
  "$(jq 'del(.resource_changes[0])' <<< "$remediation")"
