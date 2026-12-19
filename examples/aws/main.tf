# Deploys a Scalr serverless agent pool on AWS. The Scalr provider reads SCALR_HOSTNAME,
# SCALR_TOKEN, and SCALR_ACCOUNT_ID from the environment.

terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.76"
    }
    scalr = {
      source  = "scalr/scalr"
      version = "~> 3.23"
    }
  }
}

provider "aws" {
  region = "us-east-1" # AWS region
}

module "scalr_serverless_agent_pool" {
  source = "../../aws" # Outside this repository: git::https://github.com/Scalr/terraform-scalr-serverless.git//aws?ref=<tag>

  agent_pool_name  = "aws-serverless" # Scalr pool name
  ecs_limit_cpu    = 4096             # CPU units per run, 1024 = 1 vCPU
  ecs_limit_memory = 8192             # Memory per run, MB

  # For production, choose an agent version, such as "x.y.z", and upgrade it after reading the
  # changelog: https://docs.scalr.io/docs/changelog. A new release can include breaking changes.
  agent_image_tag = "latest"

  agent_environment = { # Extra agent options
    # SCALR_AGENT_DEBUG = "true"
  }

  # A persistent cache lets later runs skip the binary and provider downloads.
  # Workspaces of the pool must share one security perimeter, since the cache is shared between them.
  # scalr_agent_cache_enabled = true
}

output "agent_pool_id" {
  description = "Scalr agent pool ID"
  value       = module.scalr_serverless_agent_pool.agent_pool_id
}

output "webhook_url" {
  description = "API Gateway endpoint URL"
  value       = module.scalr_serverless_agent_pool.webhook_url
}
