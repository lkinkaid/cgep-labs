#!/usr/bin/env bash
# Test the boundary between Terraform, the detector and GitHub without AWS.
# The stub supplies Terraform's exit code and plan, not the detector's answer.
set -euo pipefail
checks=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/f3-test.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
export PATH="$tmp:$PATH" TMPDIR="$tmp"
export TF_VAR_sandbox_account_id=000000000000 F3_STATE_BUCKET=cgep-f3-state-0123456789abcdef
export fixture="$checks/synthetic-drift.json"

cat > "$tmp/terraform" <<'STUB'
#!/usr/bin/env bash
set -eu
echo "$2" >> "$TMPDIR/calls"
echo 'private Terraform diagnostic' >&2
case "$2" in
  init)
    [[ $scenario != init_error ]] || exit 1
    [[ $* == *"bucket=$F3_STATE_BUCKET"* && $* == *"allowed_account_ids=[\"$TF_VAR_sandbox_account_id\"]"* ]]
    ;;
  plan)
    [[ $* == *"-lock=false"* && $* == *"-detailed-exitcode"* ]] || exit 1
    [[ $scenario != plan_error ]] || exit 1
    [[ $scenario == clean ]] || exit 2
    ;;
  show)
    case "$scenario" in
      clean) jq 'del(.resource_drift) | .resource_changes[0].change |= (.before = .after | .actions = ["no-op"])' "$fixture" ;;
      review) jq 'del(.resource_drift)' "$fixture" ;;
      drift) cat "$fixture" ;;
      show_error) cat "$fixture"; exit 1 ;; # Even valid-looking partial output is untrusted.
      *) exit 1 ;;
    esac
    ;;
  *) exit 1 ;;
esac
STUB
chmod +x "$tmp/terraform"

expect() {
  local status=0 report
  : > "$tmp/calls"
  report=$(scenario="$1" bash "$checks/run-drift.sh" 2>&1) || status=$?
  # In particular, a failed plan must never run show against a stale file.
  [[ $status == "$2" && $(paste -sd, "$tmp/calls") == "$4" ]]
  jq -es --arg expected "$3" 'length == 1 and (.[0].reason // .[0].result) == $expected
    and (tostring | contains("synthetic") | not)' <<< "$report" >/dev/null
  printf 'PASS: %s\n' "$1"
}

expect clean      0 clean       init,plan,show
expect drift      2 drift       init,plan,show
expect review     2 review      init,plan,show
expect init_error 1 init_failed init
expect plan_error 1 plan_failed init,plan
expect show_error 1 show_failed init,plan,show
F3_STATE_BUCKET=cgep-f3-data-example expect wrong_bucket 1 invalid_backend ''
TF_VAR_sandbox_account_id=bad expect wrong_account 1 invalid_account ''
