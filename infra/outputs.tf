output "lambda_function_name" {
  value = aws_lambda_function.jobs.function_name
}

output "log_group" {
  value = aws_cloudwatch_log_group.jobs.name
}

output "schedules" {
  description = "Schedule name -> expression"
  value       = { for name, s in aws_scheduler_schedule.jobs : name => "${s.schedule_expression} (${s.schedule_expression_timezone}) ${s.state}" }
}

output "alarm_topic_arn" {
  value = aws_sns_topic.alarms.arn
}

output "alarm_name" {
  value = aws_cloudwatch_metric_alarm.jobs_errors.alarm_name
}

output "parameter_names" {
  description = "Set their values with `aws ssm put-parameter --overwrite` (see README)"
  value       = [aws_ssm_parameter.jobs_url.name, aws_ssm_parameter.jobs_secret.name]
}
