# API Management (Consumption) receives the Scalr webhook, authenticates via
# subscription key, and starts a Container Apps Job execution using managed identity.

resource "azurerm_api_management" "this" {
  name                = "${var.name}-apim"
  location            = var.location
  resource_group_name = var.resource_group_name
  publisher_name      = "Scalr"
  publisher_email     = "noreply@scalr.com"
  sku_name            = "Consumption_0"

  identity {
    type = "SystemAssigned"
  }
}

resource "azurerm_api_management_api" "webhook" {
  name                  = "scalr-webhook"
  resource_group_name   = var.resource_group_name
  api_management_name   = azurerm_api_management.this.name
  revision              = "1"
  display_name          = "Scalr Webhook"
  path                  = "webhook"
  protocols             = ["https"]
  subscription_required = true
}

resource "azurerm_api_management_api_operation" "trigger" {
  operation_id        = "trigger-agent"
  api_name            = azurerm_api_management_api.webhook.name
  api_management_name = azurerm_api_management.this.name
  resource_group_name = var.resource_group_name
  display_name        = "Trigger Agent"
  method              = "POST"
  url_template        = "/"
}

resource "azurerm_api_management_api_policy" "webhook" {
  api_name            = azurerm_api_management_api.webhook.name
  api_management_name = azurerm_api_management.this.name
  resource_group_name = var.resource_group_name

  xml_content = local.policy_xml

  lifecycle {
    precondition {
      # API Management (Consumption) rejects a larger policy document.
      condition     = length(local.policy_xml) <= 16384
      error_message = "The webhook policy exceeds the API Management limit of 16384 bytes. It embeds the agent container, so shorten the agent_environment values."
    }
  }
}

resource "azurerm_api_management_subscription" "webhook" {
  api_management_name = azurerm_api_management.this.name
  resource_group_name = var.resource_group_name
  display_name        = "Scalr Webhook"
  state               = "active"

  # AzureRM reads false on refresh but defaults to true, causing a recurring plan diff.
  allow_tracing = false
}

# The built-in Container Apps Jobs Operator role also grants listSecrets through its action wildcard.
resource "azurerm_role_definition" "apim_job_start" {
  name  = "${var.name}-apim-job-start"
  scope = var.resource_group_id

  permissions {
    actions = ["Microsoft.App/jobs/start/action"]
  }
}

moved {
  from = azurerm_role_assignment.apim_job_contributor
  to   = azurerm_role_assignment.apim_job_start
}

resource "azurerm_role_assignment" "apim_job_start" {
  scope              = azurerm_container_app_job.scalr_agent.id
  role_definition_id = azurerm_role_definition.apim_job_start.role_definition_resource_id
  principal_id       = azurerm_api_management.this.identity[0].principal_id
}

# --- Container Apps Environment & Job ---

resource "azurerm_container_app_environment" "this" {
  name                = "${var.name}-env"
  location            = var.location
  resource_group_name = var.resource_group_name

  infrastructure_subnet_id = var.subnet_id != "" ? var.subnet_id : null

  # Without a workspace, Azure only streams the logs while an execution runs. On update, the
  # provider keeps the current destination unless it is set.
  log_analytics_workspace_id = var.log_analytics_workspace_id
  logs_destination           = var.log_analytics_workspace_id != null ? "log-analytics" : null

  lifecycle {
    # Azure names the infrastructure resource group of an environment with a subnet and adds a
    # Consumption workload profile. Without this, every plan tries to clear them, and clearing the
    # resource group name replaces the environment.
    ignore_changes = [infrastructure_resource_group_name, workload_profile]
  }
}

moved {
  from = azurerm_container_app_environment_storage.terraform_cache
  to   = azurerm_container_app_environment_storage.scalr_agent_cache
}

resource "azurerm_container_app_environment_storage" "scalr_agent_cache" {
  count = var.storage_account_name != "" ? 1 : 0
  # The storage keeps its old name: a new name replaces it.
  name                         = "terraform-cache"
  container_app_environment_id = azurerm_container_app_environment.this.id
  account_name                 = var.storage_account_name
  share_name                   = var.scalr_agent_cache_share_name
  access_key                   = var.storage_account_key
  access_mode                  = "ReadWrite"
}

locals {
  use_file_cache = var.storage_account_name != ""
  has_tls_values = nonsensitive(var.tls != null)
  tls_secret_ids = var.tls_key_vault == null ? {} : {
    cert = var.tls_key_vault.cert_secret_id
    key  = var.tls_key_vault.key_secret_id
  }
  tls_secret_names = {
    cert = "scalr-agent-tls-cert"
    key  = "scalr-agent-tls-key"
  }
  use_registry = var.registry_server != ""
  cache_dir    = "/scalr-agent-cache"

  # var.agent_environment overrides these defaults; its validation keeps the token and single-run mode.
  agent_environment = merge(
    {
      SCALR_AGENT_SINGLE     = "true"
      SCALR_AGENT_DRIVER     = "local"
      SCALR_AGENT_LOG_FORMAT = "json"
    },
    # Without it, the agent takes the URL from the token, which points an mTLS pool to the mTLS host.
    var.scalr_url != null ? { SCALR_URL = var.scalr_url } : {},
    local.use_file_cache ? {
      # The agent keeps software binaries and providers here, and points each run at them.
      SCALR_AGENT_CACHE_DIR = local.cache_dir
    } : {},
    var.agent_environment,
  )

  # The agent container, in the shape of the Container Apps job start API. The job template is
  # built from it, and a job start with agent options from the webhook sends it as an override.
  # The start API accepts no volume mounts. A container started with an override keeps the
  # mounts of the job's container with the same name, so the cache mount is set there only.
  agent_container = {
    name  = "scalr-agent"
    image = var.container_image
    resources = {
      cpu    = var.container_cpu
      memory = "${var.container_memory_gb}Gi"
    }
    env = concat(
      [{ name = "SCALR_AGENT_TOKEN", secretRef = "scalr-token" }],
      local.has_tls_values || var.tls_key_vault != null ? [
        { name = "SCALR_AGENT_TLS_CERT", secretRef = local.tls_secret_names.cert },
        { name = "SCALR_AGENT_TLS_KEY", secretRef = local.tls_secret_names.key },
      ] : [],
      [for name, value in local.agent_environment : { name = name, value = value }],
    )
  }

  policy_xml = <<-XML
    <policies>
      <inbound>
        <base />
        <send-request mode="new" response-variable-name="job-response" timeout="10" ignore-error="false">
          <set-url>https://management.azure.com${azurerm_container_app_job.scalr_agent.id}/start?api-version=2024-03-01</set-url>
          <set-method>POST</set-method>
          <set-header name="Content-Type" exists-action="override">
            <value>application/json</value>
          </set-header>
          <set-body>@{
            // Scalr sends agent options, such as SCALR_AGENT_DEDICATED_TASK_ID, with each webhook.
            JObject options = null;
            try {
              options = context.Request.Body.As<JObject>(preserveContent: true)["agent_environment"] as JObject;
            } catch {
              return "{}";
            }
            if (options == null) {
              return "{}";
            }

            var allowed = new JArray();
            foreach (var option in options.Properties()) {
              if (option.Value.Type != JTokenType.String) { continue; }
              // Only options about the dedicated task. Any other option could point the agent,
              // which holds the pool token, at another server or change how it trusts one.
              if (!Regex.IsMatch(option.Name, @"^SCALR_AGENT_DEDICATED_[A-Z0-9_]+\z")) { continue; }
              allowed.Add(new JObject(new JProperty("name", option.Name), new JProperty("value", (string)option.Value)));
            }
            if (allowed.Count == 0) {
              return "{}";
            }

            // A start override replaces the image, resources and environment of the job's
            // container, so it repeats them. The container keeps the job's volume mounts.
            var container = JObject.Parse(Encoding.UTF8.GetString(Convert.FromBase64String("${base64encode(jsonencode(local.agent_container))}")));
            var env = (JArray)container["env"];
            foreach (JObject item in allowed) {
              foreach (var existing in env.Where(e => (string)e["name"] == (string)item["name"]).ToList()) {
                existing.Remove();
              }
              env.Add(item);
            }
            return new JObject(new JProperty("containers", new JArray(container))).ToString(Newtonsoft.Json.Formatting.None);
          }</set-body>
          <authentication-managed-identity resource="https://management.azure.com/" />
        </send-request>
        <return-response>
          <set-status code="@(((IResponse)context.Variables[&quot;job-response&quot;]).StatusCode)" reason="Job start" />
          <set-header name="Content-Type" exists-action="override">
            <value>application/json</value>
          </set-header>
          <set-header name="Scalr-Launcher-Type" exists-action="override">
            <value>${local.launcher_type}</value>
          </set-header>
          <set-header name="Scalr-Launcher-Version" exists-action="override">
            <value>${var.launcher_version}</value>
          </set-header>
          <set-body>{}</set-body>
        </return-response>
      </inbound>
    </policies>
  XML
  # Reported to Scalr in the Scalr-Launcher-Type response header: the service that runs the launcher.
  launcher_type = "scalr-azure-api-management"
}

# Deletes the providers-cache storage of releases before 0.1.0 only after the job that mounts it
# is replaced: Azure refuses to delete a mounted storage. Remove it once 0.1.0 is required.
resource "azurerm_container_app_environment_storage" "providers_cache" {
  count                        = 0
  name                         = "providers-cache"
  container_app_environment_id = azurerm_container_app_environment.this.id
  account_name                 = var.storage_account_name
  share_name                   = "providers-cache"
  access_key                   = var.storage_account_key
  access_mode                  = "ReadWrite"
}

# The cache volumes the job mounts. A change replaces the job: Azure refuses to delete a storage
# that a job still mounts, and Terraform would delete it before it updates the job.
resource "terraform_data" "scalr_agent_cache_mounts" {
  input = local.use_file_cache ? ["scalr-agent-cache"] : []
}

# The identity the job reads the referenced Key Vault secrets with.
resource "azurerm_user_assigned_identity" "tls" {
  count               = var.tls_key_vault != null ? 1 : 0
  name                = "${var.name}-agent-tls"
  location            = var.location
  resource_group_name = var.resource_group_name
}

# Scoped to the two secrets: the run shares the container with the agent and can use the identity.
resource "azurerm_role_assignment" "tls_key_vault" {
  for_each             = local.tls_secret_ids
  scope                = "${trimsuffix(var.tls_key_vault.key_vault_id, "/")}/secrets/${basename(each.value)}"
  role_definition_name = "Key Vault Secrets User"
  principal_id         = azurerm_user_assigned_identity.tls[0].principal_id
}

resource "azurerm_container_app_job" "scalr_agent" {
  name                         = "${var.name}-agent"
  location                     = var.location
  resource_group_name          = var.resource_group_name
  container_app_environment_id = azurerm_container_app_environment.this.id

  replica_timeout_in_seconds = var.job_timeout
  replica_retry_limit        = 0

  manual_trigger_config {
    parallelism              = 1
    replica_completion_count = 1
  }

  # The job reads the Key Vault secrets when it is created.
  depends_on = [azurerm_container_app_environment_storage.providers_cache, azurerm_role_assignment.tls_key_vault]

  lifecycle {
    replace_triggered_by = [terraform_data.scalr_agent_cache_mounts]
    # Azure sets the Consumption workload profile of the environment.
    ignore_changes = [workload_profile_name]
  }

  dynamic "registry" {
    for_each = local.use_registry ? [1] : []
    content {
      server               = var.registry_server
      username             = var.registry_username
      password_secret_name = "registry-password"
    }
  }

  secret {
    name  = "scalr-token"
    value = var.scalr_agent_token
  }

  dynamic "identity" {
    for_each = azurerm_user_assigned_identity.tls
    content {
      type         = "UserAssigned"
      identity_ids = [identity.value.id]
    }
  }

  # A versionless Key Vault secret ID is refreshed by Container Apps, and later executions use
  # the new value.
  dynamic "secret" {
    for_each = local.tls_secret_ids
    content {
      name                = local.tls_secret_names[secret.key]
      key_vault_secret_id = secret.value
      identity            = azurerm_user_assigned_identity.tls[0].id
    }
  }

  dynamic "secret" {
    for_each = local.has_tls_values ? local.tls_secret_names : {}
    content {
      name  = secret.value
      value = var.tls[secret.key]
    }
  }

  dynamic "secret" {
    for_each = local.use_registry ? [1] : []
    content {
      name  = "registry-password"
      value = var.registry_password
    }
  }

  template {
    container {
      name   = local.agent_container.name
      image  = local.agent_container.image
      cpu    = local.agent_container.resources.cpu
      memory = local.agent_container.resources.memory

      dynamic "env" {
        for_each = local.agent_container.env
        content {
          name        = env.value.name
          value       = try(env.value.value, null)
          secret_name = try(env.value.secretRef, null)
        }
      }

      dynamic "volume_mounts" {
        for_each = local.use_file_cache ? [1] : []
        content {
          name = "scalr-agent-cache"
          path = local.cache_dir
        }
      }
    }

    dynamic "volume" {
      for_each = local.use_file_cache ? [1] : []
      content {
        name         = "scalr-agent-cache"
        storage_name = azurerm_container_app_environment_storage.scalr_agent_cache[0].name
        storage_type = "AzureFile"
      }
    }
  }
}
