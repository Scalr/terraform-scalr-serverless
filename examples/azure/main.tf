# Deploys a Scalr serverless agent pool on Azure. The Scalr provider reads SCALR_HOSTNAME,
# SCALR_TOKEN, and SCALR_ACCOUNT_ID from the environment, and the azurerm provider reads
# ARM_SUBSCRIPTION_ID.

terraform {
  required_version = ">= 1.4"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.0"
    }
    scalr = {
      source = "scalr/scalr"
    }
  }
}

provider "azurerm" {
  features {}
  # Registers Microsoft.App and the other resource providers the module needs.
  resource_provider_registrations = "extended"
}

module "scalr_serverless" {
  # Outside this repository, use "git::https://github.com/Scalr/terraform-scalr-serverless.git//azure?ref=<tag>".
  source = "../../azure"

  name_prefix         = "scalr-acme"       # Must be globally unique: it names the API Management, registry, and storage account
  azure_location      = "eastus"           # Azure region
  agent_pool_name     = "azure-serverless" # Name of the pool in Scalr
  container_cpu       = 4                  # CPU cores per run
  container_memory_gb = 8                  # Memory per run in GB, 2 GB per CPU core

  # scalr_agent_cache_enabled = true # Share binaries and providers between runs. Only for workspaces that trust each other
}

output "agent_pool_id" {
  description = "Scalr agent pool ID"
  value       = module.scalr_serverless.agent_pool_id
}

output "webhook_url" {
  description = "API Management endpoint URL"
  value       = module.scalr_serverless.webhook_url
}
