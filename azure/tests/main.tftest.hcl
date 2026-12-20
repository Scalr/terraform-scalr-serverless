# Plan-only tests of the webhook module with a mocked provider: no Azure credentials needed.

mock_provider "azurerm" {
  # The provider parses these IDs even when the values come from mocks.
  mock_resource "azurerm_container_app_environment" {
    defaults = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/scalr-serverless-rg/providers/Microsoft.App/managedEnvironments/scalr-agent-env" }
  }

  mock_resource "azurerm_container_app_job" {
    defaults = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/scalr-serverless-rg/providers/Microsoft.App/jobs/scalr-agent-agent" }
  }

  mock_resource "azurerm_user_assigned_identity" {
    defaults = {
      id           = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/scalr-serverless-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/scalr-agent-agent-tls"
      principal_id = "00000000-0000-0000-0000-000000000001"
    }
  }
}

variables {
  name                = "scalr-agent"
  location            = "eastus"
  resource_group_name = "scalr-serverless-rg"
  resource_group_id   = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/scalr-serverless-rg"
  container_image     = "scalr/agent:latest"
  scalr_url           = "https://example.scalr.io"
  scalr_agent_token   = "token"
  container_cpu       = 4
  container_memory_gb = 8
  job_timeout         = 3600
  agent_environment   = {}
  launcher_version    = "0.2.0"
}

run "webhook_starts_a_single_run_agent" {
  command = plan

  module {
    source = "./modules/webhook"
  }

  assert {
    condition = (
      strcontains(local.policy_xml, "<return-response>") &&
      strcontains(local.policy_xml, ".StatusCode") &&
      strcontains(local.policy_xml, "<set-body>{}</set-body>")
    )
    error_message = "Return the job start status with an empty JSON object and no ARM response headers."
  }

  assert {
    condition     = azurerm_api_management_api.webhook.subscription_required
    error_message = "The webhook API must require a subscription key."
  }

  assert {
    condition     = azurerm_api_management_subscription.webhook.allow_tracing == false
    error_message = "The webhook subscription must keep tracing disabled to avoid drift."
  }

  assert {
    condition     = toset(one(azurerm_role_definition.apim_job_start.permissions).actions) == toset(["Microsoft.App/jobs/start/action"])
    error_message = "The webhook role must only allow starting the Container Apps Job."
  }

  assert {
    condition = (
      azurerm_role_assignment.apim_job_start.scope == azurerm_container_app_job.scalr_agent.id &&
      azurerm_role_assignment.apim_job_start.role_definition_id == azurerm_role_definition.apim_job_start.role_definition_resource_id &&
      azurerm_role_assignment.apim_job_start.principal_id == azurerm_api_management.this.identity[0].principal_id
    )
    error_message = "Assign the start role to the API Management identity on the agent job only."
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
    condition     = strcontains(azurerm_api_management_api_policy.webhook.xml_content, "<value>scalr-azure-api-management</value>")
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

run "agent_mtls_values_are_job_secrets" {
  command = plan

  module {
    source = "./modules/webhook"
  }

  variables {
    tls = { cert = "client-cert-pem", key = "client-key-pem" }
  }

  assert {
    condition = {
      for env in azurerm_container_app_job.scalr_agent.template[0].container[0].env : env.name => env.secret_name if env.secret_name != null
      } == {
      SCALR_AGENT_TOKEN    = "scalr-token"
      SCALR_AGENT_TLS_CERT = "scalr-agent-tls-cert"
      SCALR_AGENT_TLS_KEY  = "scalr-agent-tls-key"
    }
    error_message = "The agent must get the certificate and the key from job secrets."
  }

  assert {
    condition = {
      for secret in azurerm_container_app_job.scalr_agent.secret : secret.name => secret.value if startswith(secret.name, "scalr-agent-tls-")
      } == {
      "scalr-agent-tls-cert" = var.tls.cert
      "scalr-agent-tls-key"  = var.tls.key
    }
    error_message = "Each TLS secret must contain the corresponding PEM value."
  }

  assert {
    condition     = length(azurerm_user_assigned_identity.tls) == 0
    error_message = "Without Key Vault references, the job must not get an identity."
  }
}

run "agent_mtls_key_vault_grants_only_the_two_secrets" {
  command = plan

  module {
    source = "./modules/webhook"
  }

  variables {
    tls_key_vault = {
      cert_secret_id = "https://scalr-agent-kv.vault.azure.net/secrets/agent-cert"
      key_secret_id  = "https://scalr-agent-kv.vault.azure.net/secrets/agent-key"
      key_vault_id   = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/scalr-serverless-rg/providers/Microsoft.KeyVault/vaults/scalr-agent-kv/"
    }
  }

  assert {
    condition = {
      for secret in azurerm_container_app_job.scalr_agent.secret : secret.name => secret.key_vault_secret_id if startswith(secret.name, "scalr-agent-tls-")
      } == {
      "scalr-agent-tls-cert" = "https://scalr-agent-kv.vault.azure.net/secrets/agent-cert"
      "scalr-agent-tls-key"  = "https://scalr-agent-kv.vault.azure.net/secrets/agent-key"
    }
    error_message = "The job secrets must reference the Key Vault secrets."
  }

  assert {
    condition = toset([for assignment in azurerm_role_assignment.tls_key_vault : assignment.scope]) == toset([
      "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/scalr-serverless-rg/providers/Microsoft.KeyVault/vaults/scalr-agent-kv/secrets/agent-cert",
      "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/scalr-serverless-rg/providers/Microsoft.KeyVault/vaults/scalr-agent-kv/secrets/agent-key",
    ])
    error_message = "The job's identity must read only the two secrets, not the whole vault."
  }
}

run "agent_mtls_reserves_the_deprecated_tls_option_names" {
  command = plan

  module {
    source = "./modules/webhook"
  }

  variables {
    agent_environment = { SCALR_TLS_KEY_FILE = "/etc/scalr-agent/old.key" }
    tls               = { cert = "client-cert-pem", key = "client-key-pem" }
  }

  expect_failures = [var.agent_environment]
}
