# terraform/baselines/gcp/variables.tf
variable "gcp_project" { type = string }
variable "github_repo" {
  type        = string
  description = "OWNER/REPO that the WIF provider will trust."
}

variable "enable_org_policy" {
  type        = bool
  default     = false
  description = "Set to true only for a sandbox project under a Google Cloud organization where you can manage Organization Policy."
}
