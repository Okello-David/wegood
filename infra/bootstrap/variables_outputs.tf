variable "aws_region" {
  description = "AWS region for everything WeGood? creates"
  type        = string
  default     = "eu-north-1"
}

variable "github_repo" {
  description = "owner/name of the GitHub repository allowed to assume the roles"
  type        = string
  default     = "Okello-David/wegood"
}

# Copy these into GitHub: Settings -> Secrets and variables -> Actions ->
# Variables (they are not secrets; an ARN alone grants nothing).
output "state_bucket" {
  value = aws_s3_bucket.state.bucket
}

output "plan_role_arn" {
  value = aws_iam_role.plan.arn
}

output "apply_role_arn" {
  value = aws_iam_role.apply.arn
}

output "boundary_policy_arn" {
  value = aws_iam_policy.boundary.arn
}
