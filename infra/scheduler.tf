# EventBridge Scheduler: a cloud alarm clock. Each schedule invokes the same
# Lambda with a different { "job": ... } input.

resource "aws_scheduler_schedule_group" "wegood" {
  name = var.project
}

locals {
  schedules = {
    # Urgent requests nobody claimed for 10 minutes -> tell everyone.
    escalate-requests = { job = "escalate_requests", expression = "rate(5 minutes)", timezone = "UTC" }
    # Clear "bringing / ETA" once it is 4 hours old.
    expire-statuses = { job = "expire_statuses", expression = "rate(15 minutes)", timezone = "UTC" }
    # Starving / ghost town / no food messages.
    auto-messages = { job = "auto_messages", expression = "rate(30 minutes)", timezone = "UTC" }
    # The MVP job runs twice on Monday, Kampala time: at 00:05 it crowns last
    # week's MVP, at 08:05 it sends the push (it waits until 08:00 on purpose,
    # midnight is inside everyone's quiet hours). Both runs are safe to repeat.
    weekly-mvp-crown = { job = "weekly_mvp", expression = "cron(5 0 ? * MON *)", timezone = var.kampala_timezone }
    weekly-mvp-push  = { job = "weekly_mvp", expression = "cron(5 8 ? * MON *)", timezone = var.kampala_timezone }
  }
}

resource "aws_scheduler_schedule" "jobs" {
  for_each = local.schedules

  name                         = each.key
  group_name                   = aws_scheduler_schedule_group.wegood.name
  description                  = "WeGood? ${each.value.job}"
  schedule_expression          = each.value.expression
  schedule_expression_timezone = each.value.timezone
  state                        = var.schedules_enabled ? "ENABLED" : "DISABLED"

  # Run exactly on time (no random spread); these are tiny jobs.
  flexible_time_window {
    mode = "OFF"
  }

  target {
    arn      = aws_lambda_function.jobs.arn
    role_arn = aws_iam_role.scheduler.arn
    input    = jsonencode({ job = each.value.job })

    # If Lambda can't even be started (throttled, AWS hiccup), try once more
    # within 5 minutes, then give up: the next run comes soon.
    retry_policy {
      maximum_retry_attempts       = 1
      maximum_event_age_in_seconds = 300
    }
  }
}
