# CloudWatch Logs, an alarm, and SNS to email you when the alarm fires.

resource "aws_cloudwatch_log_group" "jobs" {
  name              = "/aws/lambda/${local.function}"
  retention_in_days = var.log_retention_days # without this, logs are kept (and billed) forever
}

resource "aws_sns_topic" "alarms" {
  name = "${var.project}-alarms"
}

# AWS sends a "Confirm subscription" email first. Nothing arrives until the
# link in it is clicked (Terraform shows the subscription as pending).
resource "aws_sns_topic_subscription" "email" {
  topic_arn = aws_sns_topic.alarms.arn
  protocol  = "email"
  endpoint  = var.alarm_email
}

# "Any failed run in the last 15 minutes" -> ALARM -> email. When the next
# 15 minutes are clean it goes back to OK and emails that too.
resource "aws_cloudwatch_metric_alarm" "jobs_errors" {
  alarm_name        = "${local.function}-errors"
  alarm_description = "WeGood? scheduled job failed. Check the log group ${aws_cloudwatch_log_group.jobs.name}."

  namespace   = "AWS/Lambda"
  metric_name = "Errors"
  dimensions = {
    FunctionName = aws_lambda_function.jobs.function_name
  }
  statistic           = "Sum"
  period              = 900 # 15 minutes
  evaluation_periods  = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  threshold           = 1
  # No runs at all (schedules off) is fine, not an alarm.
  treat_missing_data = "notBreaching"

  alarm_actions = [aws_sns_topic.alarms.arn]
  ok_actions    = [aws_sns_topic.alarms.arn]
}
