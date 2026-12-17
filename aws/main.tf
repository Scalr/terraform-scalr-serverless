terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # The python3.13 Lambda runtime needs 5.76.0 or later.
      version = "~> 5.76"
    }
    scalr = {
      source  = "scalr/scalr"
      version = ">= 3.23.0"
    }
    http = {
      source  = "hashicorp/http"
      version = "~> 3.0"
    }
    archive = {
      source  = "hashicorp/archive"
      version = "~> 2.0"
    }
  }
}

data "aws_availability_zones" "available" {
  state = "available"
}

# Fetch official Scalr.io IP addresses (independent module)
module "scalr_ips" {
  source = "../modules/common/scalr-ips"
}

module "api_gateway" {
  source = "./modules/api-gateway"

  name                   = var.api_gateway_name
  environment            = var.api_gateway_environment
  additional_allowed_ips = module.scalr_ips.allowed_ips
  allow_all_ingress      = var.allow_all_ingress
  lambda_invoke_arn      = module.lambda.invoke_arn
  lambda_function_name   = module.lambda.function_name
}

module "networking" {
  source = "./modules/networking"

  name                = var.vpc_name
  cidr                = "10.0.0.0/16"
  azs                 = slice(data.aws_availability_zones.available.names, 0, 2)
  public_subnet_cidrs = ["10.0.1.0/24", "10.0.2.0/24"]
}

moved {
  from = module.efs
  to   = module.efs[0]
}

module "efs" {
  count  = var.scalr_agent_cache_enabled ? 1 : 0
  source = "./modules/efs"

  name                   = var.vpc_name
  vpc_id                 = module.networking.vpc_id
  vpc_cidr               = "10.0.0.0/16"
  subnet_ids             = module.networking.public_subnet_ids
  throughput_mode        = var.scalr_agent_cache_throughput_mode
  provisioned_throughput = var.scalr_agent_cache_provisioned_throughput
}

module "lambda" {
  source = "./modules/lambda"

  subnet_ids        = module.networking.public_subnet_ids
  cluster_name      = module.ecs.cluster_name
  task_definition   = var.ecs_task_name
  container_name    = module.ecs.container_name
  security_group_id = module.ecs.security_group_id
  function_name     = var.lambda_function_name
  handler           = var.lambda_handler
  memory_size       = var.lambda_memory_size
  runtime           = var.lambda_runtime
  source_file       = "${path.module}/lambda_function.py"
  timeout           = var.lambda_timeout
}

locals {
  # Any certificate source turns on mTLS enforcement for the pool, so switching sources keeps it on.
  agent_mtls = var.scalr_agent_mtls_enabled || nonsensitive(var.scalr_agent_tls != null) || var.scalr_agent_tls_secrets != null
}

module "agent_pool" {
  source    = "../modules/scalr/agent-pool"
  scalr_url = var.scalr_url

  mtls_enforced          = local.agent_mtls
  mtls_issue_certificate = var.scalr_agent_mtls_enabled

  agent_pool_name = var.agent_pool_name
  webhook_url     = module.api_gateway.url
  webhook_headers = [
    {
      name      = "x-api-key"
      value     = module.api_gateway.api_key
      sensitive = true
    },
    {
      name      = "Content-Type"
      value     = "application/json"
      sensitive = false
    }
  ]
}

module "ecs" {
  source            = "./modules/ecs"
  vpc_id            = module.networking.vpc_id
  allow_all_ingress = var.allow_all_ingress
  limit_cpu         = var.ecs_limit_cpu
  limit_memory      = var.ecs_limit_memory
  image             = "${var.agent_image_registry}:${var.agent_image_tag}"
  cluster_name      = var.ecs_cluster_name
  task_name         = var.ecs_task_name
  # With mTLS, the agent takes the mTLS host of the account from the pool token.
  scalr_url         = local.agent_mtls ? var.scalr_url : module.agent_pool.scalr_url
  scalr_agent_token = module.agent_pool.agent_token
  agent_environment = var.agent_environment

  tls         = var.scalr_agent_mtls_enabled ? module.agent_pool.tls : var.scalr_agent_tls
  tls_secrets = var.scalr_agent_tls_secrets

  security_group_name = var.ecs_security_group_name
  task_stop_timeout   = var.ecs_task_stop_timeout

  # EFS configuration for persistent cache
  efs_file_system_id                = one(module.efs[*].file_system_id)
  scalr_agent_cache_access_point_id = one(module.efs[*].scalr_agent_cache_access_point_id)
}
