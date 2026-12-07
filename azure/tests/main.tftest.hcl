# Plan-only tests of the webhook module with a mocked provider: no Azure credentials needed.

mock_provider "azurerm" {
  # The provider parses these IDs even when the values come from mocks.
  mock_resource "azurerm_container_app_environment" {
    defaults = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/scalr-serverless-rg/providers/Microsoft.App/managedEnvironments/scalr-agent-env" }
  }

  mock_resource "azurerm_container_app_job" {
    defaults = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/scalr-serverless-rg/providers/Microsoft.App/jobs/scalr-agent-agent" }
  }
}

variables {
  name                = "scalr-agent"
  location            = "eastus"
  resource_group_name = "scalr-serverless-rg"
  container_image     = "scalr/agent:latest"
  scalr_url           = "https://example.scalr.io"
  scalr_agent_token   = "token"
  container_cpu       = 4
  container_memory_gb = 8
  job_timeout         = 3600
  max_parallel_runs   = 10
  agent_environment   = {}
  launcher_version    = "0.1.0"
}

run "webhook_starts_a_single_run_agent" {
  command = plan

  module {
    source = "./modules/webhook"
  }

  assert {
    condition     = azurerm_api_management_api.webhook.subscription_required
    error_message = "The webhook API must require a subscription key."
  }

  assert {
    condition = anytrue([
      for env in azurerm_container_app_job.scalr_agent.template[0].container[0].env :
      env.name == "SCALR_AGENT_SINGLE" && env.value == "true"
    ])
    error_message = "The agent must run in single-run mode."
  }

  assert {
    condition     = length(azurerm_container_app_environment_storage.scalr_agent_cache) == 0
    error_message = "Without a storage account, the job must not mount the cache."
  }
}

run "storage_account_enables_the_cache" {
  command = plan

  module {
    source = "./modules/webhook"
  }

  variables {
    storage_account_name         = "scalragentcache"
    storage_account_key          = "key"
    scalr_agent_cache_share_name = "terraform-cache"
  }

  assert {
    condition     = length(azurerm_container_app_job.scalr_agent.template[0].volume) == 1
    error_message = "With a storage account, the job must mount the cache share."
  }

  assert {
    condition = [
      for mount in azurerm_container_app_job.scalr_agent.template[0].container[0].volume_mounts : mount.path
      ] == [
      for env in azurerm_container_app_job.scalr_agent.template[0].container[0].env : env.value
      if env.name == "SCALR_AGENT_CACHE_DIR"
    ]
    error_message = "The agent cache directory must be the mounted cache share."
  }

  assert {
    condition = anytrue([
      for env in azurerm_container_app_job.scalr_agent.template[0].container[0].env :
      env.name == "SCALR_AGENT_TOKEN" && env.secret_name == "scalr-token"
    ])
    error_message = "The agent must read its token from the job secret."
  }

  assert {
    condition     = strcontains(azurerm_api_management_api_policy.webhook.xml_content, "<value>${var.launcher_version}</value>")
    error_message = "The webhook response must report the launcher version."
  }

  assert {
    condition     = strcontains(azurerm_api_management_api_policy.webhook.xml_content, "<value>azure-api-management</value>")
    error_message = "The webhook response must report the launcher type."
  }
}

run "policy_rejects_agent_environment_over_the_size_limit" {
  command = plan

  module {
    source = "./modules/webhook"
  }

  variables {
    # The policy embeds the agent container, so a long value exceeds the 16384-byte limit.
    agent_environment = { SCALR_AGENT_NAME = format("%012000d", 0) }
  }

  expect_failures = [azurerm_api_management_api_policy.webhook]
}
