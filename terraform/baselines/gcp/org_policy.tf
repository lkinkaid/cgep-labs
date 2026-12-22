# The Org Policy API returns canonical names with the project number, not the ID.
data "google_project" "org_policy_target" {
  count      = var.enable_org_policy ? 1 : 0
  project_id = var.gcp_project
}

resource "google_org_policy_policy" "baseline" {
  for_each = var.enable_org_policy ? toset([
    "storage.uniformBucketLevelAccess",
    "iam.disableServiceAccountKeyCreation",
    "compute.requireOsLogin",
  ]) : toset([])

  name   = "projects/${one(data.google_project.org_policy_target).number}/policies/${each.key}"
  parent = "projects/${one(data.google_project.org_policy_target).number}"

  spec {
    rules { enforce = "TRUE" }
  }
}
