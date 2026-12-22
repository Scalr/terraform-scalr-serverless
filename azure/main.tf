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

locals {
  # The launcher contract version the webhook implements, reported in the Scalr-Launcher-Version
  # response header. See https://docs.scalr.io/docs/serverless-webhooks#launcher-contract-versions.
  launcher_version = "0.2.0"
  # A repository without a registry host is on Docker Hub.
  agent_image_repository = (
    can(regex("^([^/]*[.:][^/]*|localhost)/", var.agent_image_registry))
    ? var.agent_image_registry
    : "docker.io/${var.agent_image_registry}"
  )
  agent_image = (
    var.agent_image_digest == null
    ? "${local.agent_image_repository}:${var.agent_image_tag}"
    : "${local.agent_image_repository}@${var.agent_image_digest}"
  )
  registry_credentials = startswith(lower(local.agent_image_repository), "docker.io/") ? var.docker_hub_credentials : null
}

module "resource_group" {
  source = "./modules/resource-group"

  name     = var.resource_group_name
  location = var.azure_location
}

module "networking" {
  source = "./modules/networking"

  name                = var.name_prefix
  location            = var.azure_location
  resource_group_name = module.resource_group.name
}

moved {
  from = module.storage
  to   = module.storage[0]
}

module "storage" {
  count  = var.scalr_agent_cache_enabled ? 1 : 0
  source = "./modules/storage"

  name                = var.name_prefix
  location            = var.azure_location
  resource_group_name = module.resource_group.name
  share_access_tier   = var.scalr_agent_cache_access_tier
  share_quota_gb      = var.scalr_agent_cache_quota_gb
}

module "registry" {
  source = "./modules/registry"

  name                = var.name_prefix
  location            = var.azure_location
  resource_group_name = module.resource_group.name
  source_image        = local.agent_image
  source_credentials  = local.registry_credentials
  # The first apply of a day imports latest again.
  refresh_key = endswith(local.agent_image, ":latest") ? formatdate("YYYY-MM-DD", plantimestamp()) : ""
}

module "agent_pool" {
  source    = "../modules/scalr/agent-pool"
  scalr_url = var.scalr_url

  # Switching certificate sources must keep enforcement on.
  mtls_enforced = (
    var.scalr_agent_mtls_enabled ||
    nonsensitive(var.scalr_agent_tls != null) ||
    var.scalr_agent_tls_key_vault != null
  )
  mtls_issue_certificate         = var.scalr_agent_mtls_enabled
  mtls_certificate_validity_days = var.scalr_agent_mtls_certificate_validity_days

  agent_pool_name = var.agent_pool_name
  webhook_url     = module.webhook.url
  webhook_headers = [
    {
      name      = "Ocp-Apim-Subscription-Key"
      value     = module.webhook.api_key
      sensitive = true
    },
    {
      name      = "Content-Type"
      value     = "application/json"
      sensitive = false
    }
  ]
}

module "webhook" {
  source = "./modules/webhook"

  name                         = var.name_prefix
  location                     = var.azure_location
  resource_group_name          = module.resource_group.name
  resource_group_id            = module.resource_group.id
  subnet_id                    = module.networking.subnet_id
  container_image              = module.registry.image
  registry_server              = module.registry.login_server
  registry_username            = module.registry.admin_username
  registry_password            = module.registry.admin_password
  container_cpu                = var.container_cpu
  container_memory_gb          = var.container_memory_gb
  scalr_url                    = module.agent_pool.scalr_url
  scalr_agent_token            = module.agent_pool.agent_token
  storage_account_name         = one(module.storage[*].storage_account_name)
  storage_account_key          = one(module.storage[*].storage_account_key)
  scalr_agent_cache_share_name = one(module.storage[*].scalr_agent_cache_share_name)
  job_timeout                  = var.job_timeout
  log_analytics_workspace_id   = var.log_analytics_workspace_id
  agent_environment            = var.agent_environment
  launcher_version             = local.launcher_version

  tls           = var.scalr_agent_mtls_enabled ? module.agent_pool.tls : var.scalr_agent_tls
  tls_key_vault = var.scalr_agent_tls_key_vault
}
