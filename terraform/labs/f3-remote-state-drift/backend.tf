# Add this file to the private workload directory only after establishing
# a clean local baseline. The separate state-backend/ root stays local.
terraform {
  backend "s3" {
    # Supply bucket and allowed_account_ids at init. The backend authenticates
    # before the AWS provider, so the provider's account guard isn't enough.
    region = "us-east-2"
    key    = "lab-f3/compliant-s3/terraform.tfstate"

    encrypt      = true
    use_lockfile = true # Temporary .tflock object alongside the state key.
  }
}
