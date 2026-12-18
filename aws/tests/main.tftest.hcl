# Plan-only tests of the AWS child modules with mocked providers: no AWS credentials needed.

mock_provider "aws" {
  # The provider validates these arguments even when the values come from mocks.
  mock_resource "aws_api_gateway_rest_api" {
    defaults = { execution_arn = "arn:aws:execute-api:us-east-1:123456789012:mock" }
  }

  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::123456789012:role/mock" }
  }

  mock_data "aws_iam_policy_document" {
    defaults = { json = "{}" }
  }
}

mock_provider "http" {}

# The archive provider is mocked, so the handler file is not read.
mock_provider "archive" {}

variables {
  name                   = "scalr-agent-pool-api"
  environment            = "prod"
  lambda_invoke_arn      = "arn:aws:apigateway:us-east-1:lambda:path/2015-03-31/functions/arn:aws:lambda:us-east-1:123456789012:function:scalr-agent/invocations"
  lambda_function_name   = "scalr-agent"
  additional_allowed_ips = ["192.0.2.1/32"]
  allow_all_ingress      = false

  # Inputs of the Lambda module runs.
  function_name     = "scalr-agent"
  cluster_name      = "scalr-agent-pool-cluster"
  task_definition   = "scalr-agent-run"
  container_name    = "scalr-agent-run"
  security_group_id = "sg-0123456789abcdef0"
  subnet_ids        = ["subnet-a", "subnet-b"]
  source_file       = "lambda_function.py"
  handler           = "lambda_function.lambda_handler"
  runtime           = "python3.13"
  timeout           = 30
  memory_size       = 128
}

run "scalr_allowlist_is_parsed_into_cidrs" {
  command = plan

  module {
    source = "../modules/common/scalr-ips"
  }

  override_data {
    target = data.http.scalr_allowlist
    values = { response_body = "192.0.2.1\n192.0.2.2\n" }
  }

  assert {
    condition     = output.allowed_ips == ["192.0.2.1/32", "192.0.2.2/32"]
    error_message = "The Scalr allowlist must become one /32 CIDR per line."
  }
}

run "webhook_requires_api_key_and_scalr_ips" {
  command = plan

  module {
    source = "./modules/api-gateway"
  }

  assert {
    condition     = aws_api_gateway_method.post_method.api_key_required
    error_message = "The webhook method must require an API key."
  }

  assert {
    condition     = length(aws_api_gateway_rest_api_policy.scalr_ip_restriction) == 1
    error_message = "The IP restriction policy must exist by default."
  }
}

run "allow_all_ingress_keeps_a_policy_that_allows_any_ip" {
  command = plan

  module {
    source = "./modules/api-gateway"
  }

  variables {
    allow_all_ingress = true
  }

  assert {
    condition     = local.allowed_ips == tolist(["0.0.0.0/0"])
    error_message = "allow_all_ingress must allow every IP address."
  }

  # A policy that is removed, not changed, does not reach the deployed stage.
  assert {
    condition     = length(aws_api_gateway_rest_api_policy.scalr_ip_restriction) == 1
    error_message = "allow_all_ingress must keep the resource policy."
  }
}

run "lambda_targets_the_agent_task" {
  command = plan

  module {
    source = "./modules/lambda"
  }

  assert {
    condition = aws_lambda_function.scalr_webhook.environment[0].variables == tomap({
      CLUSTER         = "scalr-agent-pool-cluster"
      TASK_DEFINITION = "scalr-agent-run"
      CONTAINER_NAME  = "scalr-agent-run"
      SECURITY_GROUP  = "sg-0123456789abcdef0"
      SUBNET_IDS      = "subnet-a,subnet-b"
    })
    error_message = "The Lambda function must receive the agent cluster, task definition, container name, and network."
  }

  assert {
    condition     = aws_lambda_function.scalr_webhook.logging_config[0].log_format == "JSON"
    error_message = "The Lambda function must write JSON logs to keep structured fields."
  }
}

run "lambda_rejects_runtimes_before_python_3_11" {
  command = plan

  module {
    source = "./modules/lambda"
  }

  variables {
    runtime = "python3.10"
  }

  expect_failures = [var.runtime]
}

run "cache_waits_for_mount_target_dns" {
  command = plan

  module {
    source = "./modules/efs"
  }

  variables {
    vpc_id          = "vpc-0123456789abcdef0"
    vpc_cidr        = "10.0.0.0/16"
    throughput_mode = "elastic"
  }

  assert {
    condition = (
      time_sleep.efs_dns.create_duration == "90s" &&
      time_sleep.efs_dns.triggers["mount_target_ids"] == join(",", aws_efs_mount_target.cache[*].id)
    )
    error_message = "Wait 90 seconds for EFS DNS whenever the mount targets change."
  }
}

run "cache_bills_provisioned_throughput_only_in_provisioned_mode" {
  command = plan

  module {
    source = "./modules/efs"
  }

  variables {
    name                   = "scalr-agent"
    vpc_id                 = "vpc-0123456789abcdef0"
    vpc_cidr               = "10.0.0.0/16"
    throughput_mode        = "elastic"
    provisioned_throughput = 100
  }

  assert {
    condition     = aws_efs_file_system.cache.provisioned_throughput_in_mibps == null
    error_message = "The elastic mode must not provision throughput."
  }
}

run "cache_provisioned_mode_requires_throughput" {
  command = plan

  module {
    source = "./modules/efs"
  }

  variables {
    name            = "scalr-agent"
    vpc_id          = "vpc-0123456789abcdef0"
    vpc_cidr        = "10.0.0.0/16"
    throughput_mode = "provisioned"
  }

  expect_failures = [aws_efs_file_system.cache]
}

run "webhook_rejects_empty_scalr_allowlist" {
  command = plan

  module {
    source = "./modules/api-gateway"
  }

  variables {
    additional_allowed_ips = []
  }

  expect_failures = [aws_api_gateway_deployment.deployment]
}

run "webhook_permission_follows_the_stage" {
  command = plan

  module {
    source = "./modules/api-gateway"
  }

  variables {
    environment = "staging"
  }

  assert {
    condition     = aws_api_gateway_stage.prod.stage_name == "staging"
    error_message = "The stage must use the environment name."
  }

  assert {
    condition     = endswith(aws_lambda_permission.api_gateway.source_arn, "/staging/POST/trigger")
    error_message = "The Lambda permission must allow the deployed stage."
  }
}

run "agent_without_mtls_reads_only_the_token_secret" {
  command = plan

  module {
    source = "./modules/ecs"
  }

  variables {
    vpc_id              = "vpc-0123456789abcdef0"
    security_group_name = "scalr-agent-tasks"
    task_name           = "scalr-agent-run"
    image               = "scalr/agent:latest"
    scalr_url           = "https://example.scalr.io"
    scalr_agent_token   = "token"
    limit_cpu           = 4096
    limit_memory        = 8192
    task_stop_timeout   = 120
    agent_environment   = {}
  }

  assert {
    condition     = [for secret in jsondecode(aws_ecs_task_definition.webhook.container_definitions)[0].secrets : secret.name] == ["SCALR_AGENT_TOKEN"]
    error_message = "Without mTLS, the agent must get only the token secret."
  }

  assert {
    condition     = length(aws_secretsmanager_secret.tls) == 0
    error_message = "Without mTLS, the module must not store a certificate or a key."
  }
}

run "agent_mtls_values_are_stored_as_secrets" {
  command = plan

  module {
    source = "./modules/ecs"
  }

  variables {
    vpc_id              = "vpc-0123456789abcdef0"
    security_group_name = "scalr-agent-tasks"
    task_name           = "scalr-agent-run"
    image               = "scalr/agent:latest"
    scalr_url           = "https://example.scalr.io"
    scalr_agent_token   = "token"
    limit_cpu           = 4096
    limit_memory        = 8192
    task_stop_timeout   = 120
    agent_environment   = {}
    tls                 = { cert = "client-cert-pem", key = "client-key-pem" }
  }

  assert {
    condition     = toset([for secret in jsondecode(aws_ecs_task_definition.webhook.container_definitions)[0].secrets : secret.name]) == toset(["SCALR_AGENT_TOKEN", "SCALR_AGENT_TLS_CERT", "SCALR_AGENT_TLS_KEY"])
    error_message = "The agent must get the certificate and the key as secrets."
  }

  assert {
    condition     = !anytrue([for env in jsondecode(aws_ecs_task_definition.webhook.container_definitions)[0].environment : startswith(env.name, "SCALR_AGENT_TLS_")])
    error_message = "The certificate and the key must not be in the plain container environment."
  }

  assert {
    condition     = keys(aws_secretsmanager_secret.tls) == ["cert", "key"]
    error_message = "The module must store the certificate and the key."
  }
}

run "agent_mtls_existing_secrets_are_read_by_the_task" {
  command = plan

  module {
    source = "./modules/ecs"
  }

  variables {
    vpc_id              = "vpc-0123456789abcdef0"
    security_group_name = "scalr-agent-tasks"
    task_name           = "scalr-agent-run"
    image               = "scalr/agent:latest"
    scalr_url           = "https://example.scalr.io"
    scalr_agent_token   = "token"
    limit_cpu           = 4096
    limit_memory        = 8192
    task_stop_timeout   = 120
    agent_environment   = {}
    tls_secrets = {
      cert_secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:agent-cert-AbCdEf"
      key_secret_arn  = "arn:aws:secretsmanager:us-east-1:123456789012:secret:agent-key-AbCdEf"
      kms_key_arn     = "arn:aws:kms:us-east-1:123456789012:key/mock"
    }
  }

  assert {
    condition     = length(aws_secretsmanager_secret.tls) == 0
    error_message = "With existing secrets, the module must not store the certificate or the key."
  }

  assert {
    condition = jsondecode(aws_iam_role_policy.ecs_task_execution_secrets.policy).Statement == [
      {
        Effect = "Allow"
        Action = "secretsmanager:GetSecretValue"
        Resource = [
          "arn:aws:secretsmanager:us-east-1:123456789012:secret:agent-cert-AbCdEf",
          "arn:aws:secretsmanager:us-east-1:123456789012:secret:agent-key-AbCdEf",
          aws_secretsmanager_secret.scalr_agent_token.arn,
        ]
      },
      {
        Effect   = "Allow"
        Action   = "kms:Decrypt"
        Resource = "arn:aws:kms:us-east-1:123456789012:key/mock"
      },
    ]
    error_message = "The task execution role must read only the module's secrets, and decrypt with the given key."
  }
}

run "agent_mtls_reserves_the_tls_options" {
  command = plan

  module {
    source = "./modules/ecs"
  }

  variables {
    vpc_id              = "vpc-0123456789abcdef0"
    security_group_name = "scalr-agent-tasks"
    task_name           = "scalr-agent-run"
    image               = "scalr/agent:latest"
    scalr_url           = "https://example.scalr.io"
    scalr_agent_token   = "token"
    limit_cpu           = 4096
    limit_memory        = 8192
    task_stop_timeout   = 120
    # The agent reads option names in any case.
    agent_environment = { scalr_agent_tls_key_file = "/etc/scalr-agent/old.key" }
    tls               = { cert = "client-cert-pem", key = "client-key-pem" }
  }

  expect_failures = [var.agent_environment]
}
