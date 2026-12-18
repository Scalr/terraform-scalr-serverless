data "aws_region" "current" {}

resource "aws_security_group" "ecs_tasks" {
  name        = var.security_group_name
  description = "Security group for ${var.cluster_name}"
  vpc_id      = var.vpc_id

  dynamic "ingress" {
    for_each = var.allow_all_ingress ? [1] : []
    content {
      from_port   = 0
      to_port     = 0
      protocol    = "-1"
      cidr_blocks = ["0.0.0.0/0"]
    }
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = var.security_group_name
  }
}

resource "aws_cloudwatch_log_group" "ecs_logs" {
  name              = "/ecs/${var.cluster_name}"
  retention_in_days = 30
}

resource "aws_iam_role" "ecs_task_execution_role" {
  name = "${var.task_name}-execution-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "ecs-tasks.amazonaws.com"
        }
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "ecs_task_execution_role_policy" {
  role       = aws_iam_role.ecs_task_execution_role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

# The agent token is stored as a plaintext secret (raw string, not JSON) so ECS
# injects it verbatim as SCALR_AGENT_TOKEN.
resource "aws_secretsmanager_secret" "scalr_agent_token" {
  name_prefix = "${var.task_name}-token-"
}

resource "aws_secretsmanager_secret_version" "scalr_agent_token" {
  secret_id     = aws_secretsmanager_secret.scalr_agent_token.id
  secret_string = var.scalr_agent_token
}

# The certificate and key may be unknown until apply, but their names are fixed.
resource "aws_secretsmanager_secret" "tls" {
  for_each    = nonsensitive(var.tls != null) ? toset(["cert", "key"]) : toset([])
  name_prefix = "${var.task_name}-tls-${each.key}-"
}

resource "aws_secretsmanager_secret_version" "tls" {
  for_each      = aws_secretsmanager_secret.tls
  secret_id     = each.value.id
  secret_string = var.tls[each.key]
}

locals {
  tls_secret_arns = var.tls_secrets != null ? {
    cert = var.tls_secrets.cert_secret_arn
    key  = var.tls_secrets.key_secret_arn
  } : { for name, secret in aws_secretsmanager_secret.tls : name => secret.arn }

  # ECS reads the latest value of each secret at task start.
  agent_secrets = merge(
    { SCALR_AGENT_TOKEN = aws_secretsmanager_secret.scalr_agent_token.arn },
    { for name, arn in local.tls_secret_arns : "SCALR_AGENT_TLS_${upper(name)}" => arn },
  )

  # The certificate and the key the module stores change together. A task definition names their
  # versions, so a task never starts with the new one of the pair and the old other.
  tls_secret_version_ids = {
    for name, version in aws_secretsmanager_secret_version.tls :
    "SCALR_AGENT_TLS_${upper(name)}" => version.version_id
  }

  # Preserve the single ARN in existing policies. JSON keeps the two branches the same type.
  secret_resources_json = (
    length(local.tls_secret_arns) == 0
    ? jsonencode(aws_secretsmanager_secret.scalr_agent_token.arn)
    : jsonencode(values(local.agent_secrets))
  )
}

resource "aws_iam_role_policy" "ecs_task_execution_secrets" {
  name = "${var.task_name}-secrets-policy"
  role = aws_iam_role.ecs_task_execution_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat([
      {
        Effect   = "Allow"
        Action   = "secretsmanager:GetSecretValue"
        Resource = jsondecode(local.secret_resources_json)
      }
      ], try(var.tls_secrets.kms_key_arn, null) != null ? [
      {
        Effect   = "Allow"
        Action   = "kms:Decrypt"
        Resource = var.tls_secrets.kms_key_arn
      }
    ] : [])
  })
}

resource "aws_iam_role" "ecs_task_role" {
  name = "${var.task_name}-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "ecs-tasks.amazonaws.com"
        }
      }
    ]
  })
}

resource "aws_iam_role_policy" "ecs_task_role_policy" {
  name = "${var.cluster_name}-log-policy"
  role = aws_iam_role.ecs_task_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat([
      {
        Effect = "Allow"
        Action = [
          "logs:CreateLogStream",
          "logs:PutLogEvents"
        ]
        Resource = "${aws_cloudwatch_log_group.ecs_logs.arn}:*"
      }
      ], var.efs_file_system_id != null ? [
      {
        Effect = "Allow"
        Action = [
          "elasticfilesystem:ClientMount",
          "elasticfilesystem:ClientWrite",
          "elasticfilesystem:ClientRootAccess"
        ]
        Resource = "arn:aws:elasticfilesystem:*:*:file-system/${var.efs_file_system_id}"
      }
    ] : [])
  })
}

resource "aws_ecs_cluster" "main" {
  name = var.cluster_name
}


locals {
  # var.agent_environment overrides these defaults; its validation keeps the token and single-run mode.
  agent_environment = merge(
    {
      SCALR_AGENT_SINGLE     = "true"
      SCALR_AGENT_DRIVER     = "local"
      SCALR_AGENT_LOG_FORMAT = "json"
    },
    # Without it, the agent takes the URL from the token, which points an mTLS pool to the mTLS host.
    var.scalr_url != null ? { SCALR_URL = var.scalr_url } : {},
    var.efs_file_system_id != null ? {
      # The agent keeps software binaries and providers here, and points each run at them.
      SCALR_AGENT_CACHE_DIR = "/scalr-agent-cache"
    } : {},
    var.agent_environment,
  )
}

resource "aws_ecs_task_definition" "webhook" {
  family                   = var.task_name
  network_mode             = "awsvpc"
  requires_compatibilities = ["FARGATE"]
  cpu                      = var.limit_cpu
  memory                   = var.limit_memory
  execution_role_arn       = aws_iam_role.ecs_task_execution_role.arn
  task_role_arn            = aws_iam_role.ecs_task_role.arn

  # Lambda launches the latest active revision. Keep the current one until ECS can read the new secrets.
  depends_on = [
    aws_secretsmanager_secret_version.scalr_agent_token,
    aws_secretsmanager_secret_version.tls,
    aws_iam_role_policy.ecs_task_execution_secrets,
  ]

  lifecycle {
    create_before_destroy = true
  }

  dynamic "volume" {
    for_each = var.efs_file_system_id != null ? [1] : []
    content {
      name = "scalr-agent-cache"

      efs_volume_configuration {
        file_system_id     = var.efs_file_system_id
        root_directory     = "/"
        transit_encryption = "ENABLED"
        authorization_config {
          access_point_id = var.scalr_agent_cache_access_point_id
        }
      }
    }
  }


  container_definitions = jsonencode([
    {
      name      = var.task_name
      image     = var.image
      essential = true

      secrets = [for name, arn in local.agent_secrets : {
        name      = name
        valueFrom = try("${arn}:::${local.tls_secret_version_ids[name]}", arn)
      }]

      environment = [for name, value in local.agent_environment : { name = name, value = value }]

      mountPoints = var.efs_file_system_id != null ? [
        {
          sourceVolume  = "scalr-agent-cache"
          containerPath = "/scalr-agent-cache"
          readOnly      = false
        }
      ] : []

      logConfiguration = {
        logDriver = "awslogs"
        options = {
          "awslogs-group"         = aws_cloudwatch_log_group.ecs_logs.name
          "awslogs-region"        = data.aws_region.current.name
          "awslogs-stream-prefix" = "ecs"
        }
      }

      stopTimeout = var.task_stop_timeout
    }
  ])
}
