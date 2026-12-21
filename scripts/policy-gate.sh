#!/usr/bin/env bash
# scripts/policy-gate.sh
# Usage: policy-gate.sh --workspace <path> [--cloud aws|azure] [--policy <dir>] [--evidence-dir <dir>]
# Requires a saved tfplan inside the workspace (from terraform plan -out=tfplan).
set -euo pipefail

POLICY_DIR="policies"
WORKSPACE=""
CLOUD="aws"
EVIDENCE_DIR=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --workspace)    WORKSPACE="$2"; shift 2 ;;
    --cloud)        CLOUD="${2:?--cloud requires aws or azure}"; shift 2 ;;
    --policy)       POLICY_DIR="$2"; shift 2 ;;
    --evidence-dir) EVIDENCE_DIR="${2:?--evidence-dir requires a directory}"; shift 2 ;;
    *) echo "Unknown arg: $1" >&2; exit 2 ;;
  esac
done

[[ -z "$WORKSPACE" ]] && { echo "Usage: $0 --workspace <path> [--cloud aws|azure] [--policy <dir>] [--evidence-dir <dir>]" >&2; exit 2; }

# Keep AWS as the default for the existing runbooks. Evaluate only the selected
# cloud's namespaces; an unrelated policy can pass without inspecting anything.
case "$CLOUD" in
  aws)
    NAMESPACES=(compliance.sc28_aws compliance.ac3_aws compliance.cm6_aws)
    EVIDENCE_DIR="${EVIDENCE_DIR:-evidence/lab-3-4}"
    ;;
  azure)
    NAMESPACES=(compliance.sc28_azure compliance.ac3_azure compliance.cm6_azure)
    EVIDENCE_DIR="${EVIDENCE_DIR:-evidence/lab-f4}"
    command -v jq >/dev/null || { echo "policy-gate: --cloud azure requires jq" >&2; exit 2; }
    ;;
  *) echo "policy-gate: unsupported cloud: $CLOUD (use aws or azure)" >&2; exit 2 ;;
esac

# Write plan.json next to tfplan. Use -chdir so a relative WORKSPACE path
# doesn't get doubled after a cd (a common bash footgun).
PLAN_JSON="$WORKSPACE/plan.json"
terraform -chdir="$WORKSPACE" show -json tfplan > "$PLAN_JSON"

# The F4 gate expects both managed resources. Reject an unrelated or empty
# plan instead of treating zero Azure resources checked as a policy pass.
if [[ "$CLOUD" == "azure" ]] && ! jq -e '
  [.planned_values.root_module | recurse(.child_modules[]?) |
    .resources[]? | select(.mode == "managed") | .type]
  | (index("azurerm_resource_group") != null and index("azurerm_storage_account") != null)
' "$PLAN_JSON" >/dev/null; then
  echo "policy-gate: Azure plan must include a managed resource group and storage account" >&2
  exit 2
fi

mkdir -p "$EVIDENCE_DIR"
EXIT=0
{
  echo "["
  FIRST=1
  for ns in "${NAMESPACES[@]}"; do
    [[ $FIRST -eq 1 ]] && FIRST=0 || printf ","
    # Capture JSON even when conftest exits non-zero; use that exit code for the gate.
    set +e
    OUT=$(conftest test --policy "$POLICY_DIR" --namespace "$ns" --output=json "$PLAN_JSON")
    STATUS=$?
    set -e
    [[ $STATUS -eq 0 ]] || EXIT=1
    printf '%s' "$OUT"
  done
  echo
  echo "]"
} > "$EVIDENCE_DIR/conftest-results.json"

if [[ $EXIT -eq 0 ]]; then echo "policy-gate: PASS"
else echo "policy-gate: FAIL"; echo "See $EVIDENCE_DIR/conftest-results.json"
fi
exit $EXIT
