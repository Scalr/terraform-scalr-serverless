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
