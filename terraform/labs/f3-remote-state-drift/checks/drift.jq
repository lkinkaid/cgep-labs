# Terraform gives the bucket and its versioning setting different addresses.
# Only the latter has the versioning_configuration block we need to inspect.
def target: "aws_s3_bucket_versioning.primary";

# Search by address, not by position in the array. No match returns null:
# that's normal in resource_drift on a clean run, but not in resource_changes.
def versioning_change:
  map(select(.address == target))
  | if length > 1 then error("ambiguous target") else .[0].change end;

# Read one change as a before/after pair on the same F3 data bucket.
# Terraform represents actions as a list: ["update"] is an in-place edit,
# whereas ["delete", "create"] would replace the resource.
def transition($action; $from; $to):
  .actions == [$action]
  and (.before.bucket | startswith("cgep-f3-data-"))
  and .before.bucket == .after.bucket
  and .before.versioning_configuration[0].status == $from
  and .after.versioning_configuration[0].status == $to;

# check-drift.sh uses jq -s, so the starting value is an array of documents.
# Unwrap one complete plan. Reject missing or partial evidence before asking
# whether the plan is clean.
if length != 1 then error("expected one plan") else .[0] end
| if (.format_version | startswith("1.") | not)
    or .complete != true or .errored != false
    or (.resource_changes | type) != "array"
    or (has("resource_drift") and (.resource_drift | type) != "array")
  then error("incomplete or unsupported plan") else . end

# Each "as" saves a comparison while keeping the whole plan available.
# Terraform can omit resource_drift when the refresh found no differences.
| (.resource_changes | versioning_change) as $planned
| (.resource_drift // []) as $drift
| ($drift | versioning_change) as $observed

# Count proposed changes across the workspace, not just on our target.
# A plan that also deletes another resource needs separate review.
| [.resource_changes[] | select(.change.actions != ["no-op"])] as $changes
| if $planned == null then error("missing F3 target")
  # No proposed changes isn't enough: code and AWS could agree on Suspended.
  elif $code == 0 then
    if ($changes | length) == 0 and ($drift | length) == 0
        and ($planned | transition("no-op"; "Enabled"; "Enabled"))
    then {result: "clean", observed: "Enabled"}
    else error("plan does not support a clean baseline") end
  # CM-3 / CM-6: read the two comparisons in order. The observed value
  # ends the first comparison and starts the second, on the very same bucket:
  # saved Enabled -> observed Suspended -> proposed Enabled.
  elif ($observed | transition("update"; "Enabled"; "Suspended"))
      and ($planned | transition("update"; "Suspended"; "Enabled"))
      and $observed.after.bucket == $planned.before.bucket
      and ($changes | length) == 1
  then {result: "drift", saved: "Enabled", observed: "Suspended", proposed: "Enabled"}
  # For example, editing the Terraform code alone can produce an update
  # without any observed drift. Don't label that as the F3 incident.
  else {result: "review"} end
# Allowlist the report fields. Never copy plan objects, names or inputs.
| . + {resource: target, plan_exit_code: $code}
