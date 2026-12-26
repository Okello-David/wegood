# SSM Parameter Store: where the Lambda finds its settings.
#
# Both are SecureString (encrypted with the free AWS-managed KMS key).
# Terraform creates them with a placeholder through a WRITE-ONLY argument
# (`value_wo`): the value is sent to AWS once and never stored in the
# Terraform state or shown in a plan. You then set the real values with the
# AWS CLI (infra/README.md, "Set the parameter values"), and Terraform leaves
# them alone. So no secret is ever in git, in the state file or in CI logs.

resource "aws_ssm_parameter" "jobs_url" {
  name        = "/${var.project}/supabase_jobs_url"
  description = "Base URL of the Supabase `jobs` Edge Function, e.g. https://<ref>.supabase.co/functions/v1/jobs"
  type        = "SecureString"
  tier        = "Standard" # free

  value_wo         = "https://placeholder.invalid/functions/v1/jobs"
  value_wo_version = 1
}

resource "aws_ssm_parameter" "jobs_secret" {
  name        = "/${var.project}/jobs_secret"
  description = "Shared secret, same value as JOBS_SECRET in Supabase"
  type        = "SecureString"
  tier        = "Standard"

  value_wo         = "placeholder-set-me-with-the-aws-cli"
  value_wo_version = 1
}
