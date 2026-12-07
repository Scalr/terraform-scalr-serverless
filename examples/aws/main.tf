# Deploys a Scalr serverless agent pool on AWS. The Scalr provider reads SCALR_HOSTNAME,
# SCALR_TOKEN, and SCALR_ACCOUNT_ID from the environment.

terraform {
  required_version = ">= 1.2"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.76"
    }
    scalr = {
      source = "scalr/scalr"
    }
  }
}

provider "aws" {
  region = "us-east-1"
}

module "scalr_serverless" {
  # Outside this repository, use "git::https://github.com/Scalr/terraform-scalr-serverless.git//aws?ref=<tag>".
  source = "../../aws"

  agent_pool_name  = "aws-serverless" # Name of the pool in Scalr
  ecs_limit_cpu    = 4096             # CPU units per run (1024 = 1 vCPU)
  ecs_limit_memory = 8192             # Memory per run in MB

  # scalr_agent_cache_enabled = true # Share binaries and providers between runs. Only for workspaces that trust each other
}

output "agent_pool_id" {
  description = "Scalr agent pool ID"
  value       = module.scalr_serverless.agent_pool_id
}

output "webhook_url" {
  description = "API Gateway endpoint URL"
  value       = module.scalr_serverless.webhook_url
}
