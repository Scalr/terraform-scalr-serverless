# Plan-only tests of the root configuration with mocked providers: no Azure or Scalr credentials needed.

mock_provider "azurerm" {
  # The provider parses these IDs even when the values come from mocks.
  mock_resource "azurerm_resource_group" {
    defaults = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/scalr-serverless-rg" }
  }

  mock_resource "azurerm_container_registry" {
    defaults = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/scalr-serverless-rg/providers/Microsoft.ContainerRegistry/registries/scalrserverlessacr" }
  }

  mock_resource "azurerm_subnet" {
    defaults = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/scalr-serverless-rg/providers/Microsoft.Network/virtualNetworks/scalr-agent-vnet/subnets/scalr-agent-cae" }
  }

  mock_resource "azurerm_network_security_group" {
    defaults = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/scalr-serverless-rg/providers/Microsoft.Network/networkSecurityGroups/scalr-agent-cae-nsg" }
  }

  mock_resource "azurerm_container_app_environment" {
    defaults = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/scalr-serverless-rg/providers/Microsoft.App/managedEnvironments/scalr-agent-env" }
  }

  mock_resource "azurerm_container_app_job" {
    defaults = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/scalr-serverless-rg/providers/Microsoft.App/jobs/scalr-agent-agent" }
  }
}

mock_provider "scalr" {
  mock_data "scalr_current_account" {
    defaults = { id = "acc-mock", name = "example" }
  }
}

# With the cache off, the root passes null storage inputs to the webhook module. The plan failed when
# the module read null as a storage account and tried to mount it.
run "cache_is_off_by_default" {
  command = plan

  assert {
    condition     = length(module.storage) == 0
    error_message = "The cache storage must not exist by default."
  }
}

run "agent_mtls_accepts_either_values_or_key_vault_secrets" {
  command = plan

  variables {
    scalr_agent_tls = { cert = "client-cert-pem", key = "client-key-pem" }
    scalr_agent_tls_key_vault = {
      cert_secret_id = "https://scalr-agent-kv.vault.azure.net/secrets/agent-cert"
      key_secret_id  = "https://scalr-agent-kv.vault.azure.net/secrets/agent-key"
      key_vault_id   = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/scalr-serverless-rg/providers/Microsoft.KeyVault/vaults/scalr-agent-kv"
    }
  }

  expect_failures = [var.scalr_agent_tls]
}

run "agent_mtls_requires_both_the_certificate_and_the_key" {
  command = plan

  variables {
    scalr_agent_tls = { cert = "client-cert-pem", key = null }
  }

  expect_failures = [var.scalr_agent_tls]
}

run "agent_mtls_plans_with_a_module_issued_certificate" {
  command = plan

  variables {
    scalr_agent_mtls_enabled                   = true
    scalr_agent_mtls_certificate_validity_days = 7
  }
}

run "agent_mtls_rejects_invalid_certificate_validity_days" {
  command = plan

  variables {
    scalr_agent_mtls_enabled                   = true
    scalr_agent_mtls_certificate_validity_days = 731
  }

  expect_failures = [var.scalr_agent_mtls_certificate_validity_days]
}

run "agent_mtls_plans_with_agent_1_17_and_the_mtls_host" {
  command = plan

  variables {
    scalr_agent_mtls_enabled = true
    agent_image_tag          = "1.17.0"
    scalr_url                = "https://example.mtls.scalr.io"
  }
}

# An older agent ignores the certificate options, and the mTLS host rejects it.
run "agent_mtls_rejects_an_agent_before_1_17" {
  command = plan

  variables {
    scalr_agent_mtls_enabled = true
    agent_image_tag          = "v1.16.0-rc1"
  }

  expect_failures = [var.agent_image_tag]
}

# The regular host rejects the agents of a pool with mTLS enforcement.
run "agent_mtls_rejects_the_regular_scalr_url" {
  command = plan

  variables {
    scalr_agent_mtls_enabled = true
    scalr_url                = "https://example.scalr.io?host=example.mtls.scalr.io"
    agent_environment        = { Scalr_Url = "https://example.scalr.io" }
  }

  expect_failures = [var.scalr_url, var.agent_environment]
}

run "agent_mtls_skips_a_tag_that_is_not_a_version" {
  command = plan

  variables {
    scalr_agent_mtls_enabled = true
    agent_image_tag          = "1.2platform-202612"
  }
}

run "agent_mtls_key_vault_rejects_a_secret_of_another_vault" {
  command = plan

  variables {
    scalr_agent_tls_key_vault = {
      cert_secret_id = "https://scalr-agent-kv.vault.azure.net/secrets/agent-cert"
      key_secret_id  = "https://scalr-agent-kv.vault.azure.net/secrets/agent-key"
      key_vault_id   = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/scalr-serverless-rg/providers/Microsoft.KeyVault/vaults/other-kv"
    }
  }

  expect_failures = [var.scalr_agent_tls_key_vault]
}

run "agent_mtls_key_vault_rejects_a_versioned_secret" {
  command = plan

  variables {
    scalr_agent_tls_key_vault = {
      cert_secret_id = "https://scalr-agent-kv.vault.azure.net/secrets/agent-cert"
      key_secret_id  = "https://scalr-agent-kv.vault.azure.net/secrets/agent-key/0123456789abcdef0123456789abcdef"
      key_vault_id   = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/scalr-serverless-rg/providers/Microsoft.KeyVault/vaults/scalr-agent-kv"
    }
  }

  expect_failures = [var.scalr_agent_tls_key_vault]
}

run "default_image_uses_docker_hub_credentials" {
  command = plan

  variables {
    docker_hub_credentials = { username = "reader", token = "test-token" }
  }

  assert {
    condition     = local.registry_credentials == var.docker_hub_credentials
    error_message = "The default agent image must use the supplied Docker Hub credentials."
  }
}

run "other_registries_never_receive_docker_hub_credentials" {
  command = plan

  variables {
    agent_image_registry   = "docker.io.example.com/acme/agent"
    docker_hub_credentials = { username = "reader", token = "test-token" }
  }

  assert {
    condition     = local.registry_credentials == null
    error_message = "Only docker.io can receive Docker Hub credentials."
  }
}

run "docker_hub_credentials_require_a_token" {
  command = plan

  variables {
    docker_hub_credentials = { username = "reader", token = " " }
  }

  expect_failures = [var.docker_hub_credentials]
}

run "agent_image_pinned_by_digest" {
  command = plan

  variables {
    agent_image_digest = "sha256:${sha256("agent")}"
  }

  assert {
    condition = (
      local.agent_image == "docker.io/scalr/agent@${var.agent_image_digest}" &&
      endswith(module.registry.image, "/scalr/agent@${var.agent_image_digest}")
    )
    error_message = "Import and run the same digest without appending the default tag."
  }
}

run "agent_image_rejects_incomplete_digest" {
  command = plan

  variables {
    agent_image_digest = "sha256:abcd"
  }

  expect_failures = [var.agent_image_digest]
}
