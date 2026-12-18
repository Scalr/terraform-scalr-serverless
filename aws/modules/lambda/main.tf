data "aws_caller_identity" "this" {}

data "aws_partition" "current" {}

data "aws_region" "current" {}

locals {
  arn_scope           = "${data.aws_region.current.name}:${data.aws_caller_identity.this.account_id}"
  log_group_arn       = "arn:${data.aws_partition.current.partition}:logs:${local.arn_scope}:log-group:/aws/lambda/${var.function_name}"
  ecs_arn_prefix      = "arn:${data.aws_partition.current.partition}:ecs:${local.arn_scope}"
  task_definition_arn = "${local.ecs_arn_prefix}:task-definition/${var.task_definition}"
}

resource "aws_iam_role" "lambda_execution_role" {
  name = "${var.function_name}-lambda"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "lambda.amazonaws.com"
        }
      }
    ]
  })
}

resource "aws_iam_role_policy" "lambda_execution_policy" {
  name = "${var.function_name}_lambda_policy"
  role = aws_iam_role.lambda_execution_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "logs:CreateLogGroup",
          "logs:CreateLogStream",
          "logs:PutLogEvents"
        ]
        Resource = [local.log_group_arn, "${local.log_group_arn}:*"]
      },
      {
        # The handler names the family without a revision, so allow the ARN with and without one.
        Effect   = "Allow"
        Action   = "ecs:RunTask"
        Resource = [local.task_definition_arn, "${local.task_definition_arn}:*"]
        Condition = {
          ArnEquals = { "ecs:cluster" = "${local.ecs_arn_prefix}:cluster/${var.cluster_name}" }
        }
      },
      {
        # RunTask tags the task with the run IDs from the webhook.
        Effect   = "Allow"
        Action   = "ecs:TagResource"
        Resource = "${local.ecs_arn_prefix}:task/${var.cluster_name}/*"
        Condition = {
          StringEquals = { "ecs:CreateAction" = "RunTask" }
        }
      },
      {
        Effect   = "Allow"
        Action   = "iam:PassRole"
        Resource = var.task_role_arns
        Condition = {
          StringEquals = { "iam:PassedToService" = "ecs-tasks.amazonaws.com" }
        }
      }
    ]
  })
}


data "archive_file" "lambda_zip" {
  type        = "zip"
  output_path = "${path.module}/lambda_function.zip"
  source_file = var.source_file
}

resource "aws_lambda_function" "scalr_webhook" {
  filename         = data.archive_file.lambda_zip.output_path
  source_code_hash = data.archive_file.lambda_zip.output_base64sha256
  function_name    = var.function_name
  role             = aws_iam_role.lambda_execution_role.arn
  handler          = var.handler
  runtime          = var.runtime
  timeout          = var.timeout
  memory_size      = var.memory_size

  # JSON logs carry the handler's structured fields and the Lambda request ID.
  # INFO keeps the platform REPORT records with duration and timeout status.
  logging_config {
    log_format            = "JSON"
    application_log_level = "INFO"
    system_log_level      = "INFO"
  }

  environment {
    variables = {
      SUBNET_IDS      = join(",", var.subnet_ids)
      CLUSTER         = var.cluster_name
      TASK_DEFINITION = var.task_definition
      CONTAINER_NAME  = var.container_name
      SECURITY_GROUP  = var.security_group_id
    }
  }
}
