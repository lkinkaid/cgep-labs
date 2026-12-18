# Copy this beside main.tf before adding any import or bucket declarations.
# The plan then verifies Terraform's identity without managing AWS resources.
data "aws_caller_identity" "current" {}

output "caller_account" {
  description = "AWS account actually seen by the Terraform provider."
  value       = data.aws_caller_identity.current.account_id
}
