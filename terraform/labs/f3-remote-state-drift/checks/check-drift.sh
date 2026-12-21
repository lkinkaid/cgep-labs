#!/usr/bin/env bash
# Classify a completed plan, never run one. Pass Terraform's detailed exit
# code as $1 and pipe the matching `terraform show -json` document to stdin.
set -euo pipefail

# With -detailed-exitcode, 0 means no proposed changes, 1 means planning
# failed, and 2 means changes are pending. Only the JSON can tell us why.
if [[ $# != 1 || ! $1 =~ ^[012]$ ]]; then
  echo "Usage: bash check-drift.sh <plan-exit-code: 0|1|2> [< plan.json]" >&2
  exit 1
fi

# A failed plan has no trustworthy JSON. In particular, don't read a saved
# plan left behind by an earlier successful invocation.
if [[ $1 == 1 ]]; then
  echo '{"plan_exit_code":1,"result":"error","reason":"plan_failed"}'
  exit 1
fi

# Resolve drift.jq relative to this script, not the caller's working directory.
CHECK_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

# --argjson gives the filter a numeric $code. -s wraps all input documents
# in an array so it can require exactly one plan. -c emits one compact report
# and -e makes an empty result fail instead of silently passing.
# Keep jq diagnostics private: parse errors can contain parts of the input.
if ! summary=$(jq -ces --argjson code "$1" -f "$CHECK_DIR/drift.jq" 2>/dev/null); then
  printf '{"plan_exit_code":%s,"result":"error","reason":"invalid_plan"}\n' "$1"
  exit 1
fi

printf '%s\n' "$summary"
# Preserve exit 2 for both "drift" and "review". The report distinguishes
# them, but neither should turn a future CI run green just because jq worked.
exit "$1"
