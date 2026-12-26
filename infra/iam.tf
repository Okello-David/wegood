# Least privilege: each role can do exactly what its job needs, on exactly
# our resources. Both roles also carry the boundary from infra/bootstrap.

# ---------------------------------------------------------------------------
# The Lambda's role
# ---------------------------------------------------------------------------
data "aws_iam_policy_document" "lambda_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "lambda" {
  name                 = "${var.project}-lambda-jobs"
  assume_role_policy   = data.aws_iam_policy_document.lambda_trust.json
  permissions_boundary = data.aws_iam_policy.boundary.arn
}

data "aws_iam_policy_document" "lambda" {
  # Read the two parameters, by exact name. Nothing else in SSM.
  statement {
    sid       = "ReadOurTwoParameters"
    actions   = ["ssm:GetParameters"]
    resources = [aws_ssm_parameter.jobs_url.arn, aws_ssm_parameter.jobs_secret.arn]
  }
  # SecureString values are encrypted with the AWS-managed `aws/ssm` key.
  # Decrypt is allowed only when SSM asks on the function's behalf.
  statement {
    sid       = "DecryptViaSsmOnly"
    actions   = ["kms:Decrypt"]
    resources = ["*"]
    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["ssm.${local.region}.amazonaws.com"]
    }
  }
  # Write log lines into its own log group. Not CreateLogGroup: Terraform
  # makes the group (with 14-day retention) so Lambda can't make one that
  # keeps logs forever.
  statement {
    sid       = "WriteOwnLogs"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.jobs.arn}:*"]
  }
}

resource "aws_iam_role_policy" "lambda" {
  name   = "jobs"
  role   = aws_iam_role.lambda.id
  policy = data.aws_iam_policy_document.lambda.json
}

# ---------------------------------------------------------------------------
# EventBridge Scheduler's role: may invoke this one function, nothing else
# ---------------------------------------------------------------------------
data "aws_iam_policy_document" "scheduler_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["scheduler.amazonaws.com"]
    }
    # Only schedules in this account may use the role ("confused deputy" guard).
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account]
    }
  }
}

resource "aws_iam_role" "scheduler" {
  name                 = "${var.project}-scheduler-invoke"
  assume_role_policy   = data.aws_iam_policy_document.scheduler_trust.json
  permissions_boundary = data.aws_iam_policy.boundary.arn
}

resource "aws_iam_role_policy" "scheduler" {
  name = "invoke-jobs"
  role = aws_iam_role.scheduler.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "lambda:InvokeFunction"
      Resource = [aws_lambda_function.jobs.arn, "${aws_lambda_function.jobs.arn}:*"]
    }]
  })
}
