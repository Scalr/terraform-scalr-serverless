# Deploys a Scalr serverless agent pool on Azure. The Scalr provider reads SCALR_HOSTNAME,
# SCALR_TOKEN, and SCALR_ACCOUNT_ID from the environment, and the azurerm provider reads
# ARM_SUBSCRIPTION_ID.

terraform {
  required_version = ">= 1.10"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.17"
    }
    scalr = {
      source  = "scalr/scalr"
      version = "~> 3.23"
    }
  }
}

provider "azurerm" {
  features {}                                  # Required by azurerm
  resource_provider_registrations = "extended" # Registers Microsoft.App
}

module "scalr_serverless_agent_pool" {
  source = "../../azure" # Outside this repository: git::https://github.com/Scalr/terraform-scalr-serverless.git//azure?ref=<tag>

  name_prefix         = "scalr-acme"       # Globally unique name prefix
  azure_location      = "eastus"           # Azure region
  agent_pool_name     = "azure-serverless" # Scalr pool name
  container_cpu       = 4                  # CPU cores per run
  container_memory_gb = 8                  # Memory per run, GB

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
  description = "API Management endpoint URL"
  value       = module.scalr_serverless_agent_pool.webhook_url
}
