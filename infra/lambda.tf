# The Lambda function: one small file, no npm packages (fetch and the AWS SDK
# are built into the Node.js runtime).

data "archive_file" "jobs" {
  type        = "zip"
  source_file = "${path.module}/lambda/index.mjs"
  output_path = "${path.module}/.build/jobs.zip"
  # The zip stores file permissions. A laptop checkout (0664) and a GitHub
  # runner (0644) would give different zips, so `plan` in CI would always
  # show a change. A fixed mode makes the zip identical everywhere.
  output_file_mode = "0644"
}

resource "aws_lambda_function" "jobs" {
  function_name = local.function
  description   = "Calls the Supabase `jobs` Edge Function for WeGood?'s scheduled jobs"
  role          = aws_iam_role.lambda.arn
  runtime       = var.lambda_runtime
  handler       = "index.handler"
  architectures = ["arm64"] # Graviton: ~20% cheaper per ms, same code.
  memory_size   = 128       # The smallest size; it only waits on one HTTP call.
  timeout       = 15        # The fetch itself gives up after 8 s.

  filename         = data.archive_file.jobs.output_path
  source_code_hash = data.archive_file.jobs.output_base64sha256

  environment {
    variables = {
      # Parameter NAMES only. The values are read from SSM at cold start.
      PARAM_URL    = aws_ssm_parameter.jobs_url.name
      PARAM_SECRET = aws_ssm_parameter.jobs_secret.name
    }
  }

  logging_config {
    log_format = "Text"
    log_group  = aws_cloudwatch_log_group.jobs.name
  }

  # The log group must exist first: the role isn't allowed to create it.
  depends_on = [aws_cloudwatch_log_group.jobs, aws_iam_role_policy.lambda]
}

# Scheduler invokes the function asynchronously. Lambda would retry a failed
# async run twice by itself; turn that off so one failure = one error in the
# metric (and the next scheduled run is only minutes away anyway).
resource "aws_lambda_function_event_invoke_config" "jobs" {
  function_name                = aws_lambda_function.jobs.function_name
  maximum_retry_attempts       = 0
  maximum_event_age_in_seconds = 300
}
