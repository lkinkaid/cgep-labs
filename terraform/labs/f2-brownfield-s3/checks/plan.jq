def source_bucket: .address == "aws_s3_bucket.imported";

# Adoption is an import of exactly one bucket, with no infrastructure changes.
def adoption:
  length == 1
  and (.[0] | source_bucket
    and .change.importing.id == $bucket
    and .change.after.bucket == $bucket
    and .change.actions == ["no-op"]);

# Remediation can add controls or a log bucket, but the imported bucket must
# already exist and keep its name. A replace action includes a delete.
def remediation:
  map(select(source_bucket)) as $source
  | ($source | length) == 1
    and ($source[0].change
      | .importing == null
        and .before.bucket == $bucket
        and .after.bucket == $bucket
        and (.actions == ["update"] or .actions == ["no-op"]))
    and all(.[]; .change.actions == ["no-op"]
      or .change.actions == ["create"]
      or .change.actions == ["update"]);

(.resource_changes // [])
| if $phase == "adoption" then adoption
  elif $phase == "remediation" then remediation
  else error("expected phase adoption or remediation")
  end
