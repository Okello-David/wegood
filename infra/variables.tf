variable "aws_region" {
  description = "AWS region. eu-north-1 (Stockholm) is close to the Supabase EU regions."
  type        = string
  default     = "eu-north-1"
}

variable "project" {
  description = "Name prefix for every resource (the IAM policies expect 'wegood')"
  type        = string
  default     = "wegood"
}

variable "alarm_email" {
  description = "Where the CloudWatch alarm sends email. Set in terraform.tfvars (git-ignored) or TF_VAR_alarm_email."
  type        = string
  sensitive   = true

  validation {
    condition     = can(regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", var.alarm_email))
    error_message = "alarm_email must be an email address."
  }
}

variable "schedules_enabled" {
  description = "Turn the 5 schedules on. Keep false until /wegood/supabase_jobs_url points at a reachable Supabase, or every run fails and emails you."
  type        = bool
  default     = false
}

variable "log_retention_days" {
  description = "How long CloudWatch keeps the Lambda logs"
  type        = number
  default     = 14
}

variable "lambda_runtime" {
  description = "Lambda Node.js runtime"
  type        = string
  default     = "nodejs22.x"
}

variable "kampala_timezone" {
  description = "Time zone for the weekly MVP schedules (the rooms' default)"
  type        = string
  default     = "Africa/Kampala"
}
