# What the two GitHub roles may do. Kept apart from main.tf because it's long.

locals {
  arn_prefix = "arn:aws:%s:${local.region}:${local.account}"
  lambda_fn  = format("${local.arn_prefix}:function:wegood-*", "lambda")
  log_groups = format("${local.arn_prefix}:log-group:/aws/lambda/wegood-*", "logs")
  sns_topics = format("${local.arn_prefix}:wegood-*", "sns")
  alarms     = format("${local.arn_prefix}:alarm:wegood-*", "cloudwatch")
  params     = format("${local.arn_prefix}:parameter/wegood/*", "ssm")
  sched_grp  = format("${local.arn_prefix}:schedule-group/wegood", "scheduler")
  schedules  = format("${local.arn_prefix}:schedule/wegood/*", "scheduler")
  roles      = "arn:aws:iam::${local.account}:role/wegood-*"
  # The workload roles the main config creates. NOT wegood-gha-*: the apply
  # role can't touch itself or the plan role.
  workload_roles = [
    "arn:aws:iam::${local.account}:role/wegood-lambda-*",
    "arn:aws:iam::${local.account}:role/wegood-scheduler-*",
  ]
}

# ---------------------------------------------------------------------------
# Permissions boundary
# ---------------------------------------------------------------------------
# A boundary is a ceiling: a role's real permissions are the overlap of its
# own policies and its boundary. The apply role may only create roles that
# carry this boundary, so even a bad (or malicious) change merged to main
# can't make a role more powerful than "read our 2 parameters, write our
# logs, invoke our Lambda". Without it, "may create roles" = "may create an
# admin role".
resource "aws_iam_policy" "boundary" {
  name        = "wegood-workload-boundary"
  description = "Ceiling for every role the wegood Terraform config creates"
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Effect = "Allow", Action = ["ssm:GetParameters", "ssm:GetParameter"], Resource = local.params },
      {
        Effect    = "Allow", Action = "kms:Decrypt", Resource = "*",
        Condition = { StringEquals = { "kms:ViaService" = "ssm.${local.region}.amazonaws.com" } }
      },
      { Effect = "Allow", Action = ["logs:CreateLogStream", "logs:PutLogEvents"], Resource = "${local.log_groups}:*" },
      { Effect = "Allow", Action = "lambda:InvokeFunction", Resource = [local.lambda_fn, "${local.lambda_fn}:*"] },
    ]
  })
}

# ---------------------------------------------------------------------------
# Read-only (plan). Also attached to the apply role, which plans first.
# ---------------------------------------------------------------------------
data "aws_iam_policy_document" "read" {
  statement {
    sid = "ReadWhatTerraformManages"
    actions = [
      "lambda:Get*", "lambda:List*",
      "iam:Get*", "iam:List*",
      "logs:Describe*", "logs:ListTagsForResource", "logs:ListTagsLogGroup",
      "scheduler:Get*", "scheduler:List*",
      "sns:Get*", "sns:List*",
      "cloudwatch:Describe*", "cloudwatch:ListTagsForResource",
      "ssm:DescribeParameters", "ssm:ListTagsForResource",
      "sts:GetCallerIdentity",
    ]
    resources = ["*"]
  }
  # Terraform reads a parameter's metadata. Values are write-only in our
  # config (never in state) and this role has no kms:Decrypt, so it can't
  # read the secret's real value.
  statement {
    sid       = "ReadOurParameters"
    actions   = ["ssm:GetParameter", "ssm:GetParameters"]
    resources = [local.params]
  }
  statement {
    sid       = "StateBucket"
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.state.arn]
  }
  statement {
    sid       = "ReadState"
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.state.arn}/*"]
  }
  # `plan` takes the lock too: S3-native locking writes a <key>.tflock file.
  statement {
    sid       = "StateLock"
    actions   = ["s3:PutObject", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.state.arn}/*.tflock"]
  }
}

resource "aws_iam_role_policy" "plan_read" {
  name   = "read"
  role   = aws_iam_role.plan.id
  policy = data.aws_iam_policy_document.read.json
}

resource "aws_iam_role_policy" "apply_read" {
  name   = "read"
  role   = aws_iam_role.apply.id
  policy = data.aws_iam_policy_document.read.json
}

# ---------------------------------------------------------------------------
# Write (apply): wegood-* resources only
# ---------------------------------------------------------------------------
data "aws_iam_policy_document" "write" {
  statement {
    sid       = "State"
    actions   = ["s3:PutObject", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.state.arn}/*"]
  }
  statement {
    sid       = "Lambda"
    actions   = ["lambda:*"]
    resources = [local.lambda_fn, "${local.lambda_fn}:*"]
  }
  statement {
    sid = "Logs"
    actions = [
      "logs:CreateLogGroup", "logs:DeleteLogGroup", "logs:PutRetentionPolicy",
      "logs:DeleteRetentionPolicy", "logs:TagResource", "logs:UntagResource", "logs:TagLogGroup",
    ]
    resources = [local.log_groups, "${local.log_groups}:*"]
  }
  statement {
    sid       = "Scheduler"
    actions   = ["scheduler:*"]
    resources = [local.sched_grp, local.schedules]
  }
  statement {
    sid       = "Sns"
    actions   = ["sns:*"]
    resources = [local.sns_topics]
  }
  statement {
    sid       = "Alarms"
    actions   = ["cloudwatch:PutMetricAlarm", "cloudwatch:DeleteAlarms", "cloudwatch:TagResource", "cloudwatch:UntagResource"]
    resources = [local.alarms]
  }
  statement {
    sid       = "Parameters"
    actions   = ["ssm:PutParameter", "ssm:DeleteParameter", "ssm:AddTagsToResource", "ssm:RemoveTagsFromResource"]
    resources = [local.params]
  }
  # Creating roles and giving them permissions is allowed ONLY with the
  # boundary attached (see above).
  statement {
    sid       = "RolesOnlyWithBoundary"
    actions   = ["iam:CreateRole", "iam:PutRolePolicy", "iam:AttachRolePolicy", "iam:PutRolePermissionsBoundary"]
    resources = local.workload_roles
    condition {
      test     = "StringEquals"
      variable = "iam:PermissionsBoundary"
      values   = [aws_iam_policy.boundary.arn]
    }
  }
  statement {
    sid = "ManageWorkloadRoles"
    actions = [
      "iam:DeleteRole", "iam:DeleteRolePolicy", "iam:DetachRolePolicy", "iam:UpdateRole",
      "iam:UpdateRoleDescription", "iam:UpdateAssumeRolePolicy", "iam:TagRole", "iam:UntagRole",
    ]
    resources = local.workload_roles
  }
  # Hand a role to Lambda / Scheduler, and only to them.
  statement {
    sid       = "PassWorkloadRoles"
    actions   = ["iam:PassRole"]
    resources = local.workload_roles
    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["lambda.amazonaws.com", "scheduler.amazonaws.com"]
    }
  }
  # Never remove the ceiling.
  statement {
    sid       = "KeepTheBoundary"
    effect    = "Deny"
    actions   = ["iam:DeleteRolePermissionsBoundary"]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "apply_write" {
  name   = "write"
  role   = aws_iam_role.apply.id
  policy = data.aws_iam_policy_document.write.json
}
