variable "name" {
  description = "Name prefix for Container Apps resources"
  type        = string
}

variable "location" {
  description = "Azure region"
  type        = string
}

variable "resource_group_name" {
  description = "Resource group name"
  type        = string
}

variable "resource_group_id" {
  description = "Resource group ID for the custom role that starts the agent job"
  type        = string
}

variable "subnet_id" {
  description = "Optional subnet ID for the Container Apps environment"
  type        = string
  default     = ""
}

variable "container_image" {
  description = "Container image for Scalr agent runs"
  type        = string
}

variable "container_cpu" {
  description = "CPU cores for each agent container"
  type        = number
}

variable "container_memory_gb" {
  description = "Memory in GB for each agent container"
  type        = number
}

variable "scalr_url" {
  description = "Scalr URL the agent connects to. Without it, the agent takes the URL from its token"
  type        = string
  default     = null
}

variable "scalr_agent_token" {
  description = "Scalr agent pool token"
  type        = string
  sensitive   = true
}

variable "registry_server" {
  description = "Container registry login server (e.g. myacr.azurecr.io)"
  type        = string
  default     = ""
}

variable "registry_username" {
  description = "Container registry username"
  type        = string
  default     = ""
}

variable "registry_password" {
  description = "Container registry password"
  type        = string
  default     = ""
  sensitive   = true
}

variable "storage_account_name" {
  description = "Azure Files storage account name for cache (optional)"
  type        = string
  default     = ""
  # The root passes null when the cache is off.
  nullable = false
}

variable "storage_account_key" {
  description = "Azure Files storage account key for cache (optional)"
  type        = string
  default     = ""
  # The root passes null when the cache is off.
  nullable  = false
  sensitive = true
}

variable "scalr_agent_cache_share_name" {
  description = "Azure Files share for the agent cache"
  type        = string
  default     = ""
  # The root passes null when the cache is off.
  nullable = false
}

variable "job_timeout" {
  description = "Maximum run time per agent job in seconds"
  type        = number
}

variable "agent_environment" {
  type        = map(string)
  description = "Extra environment variables for the agent container, such as SCALR_AGENT_* options. Values are not secret"

  validation {
    condition = alltrue([
      for name in keys(var.agent_environment) :
      !contains(["SCALR_AGENT_TOKEN", "SCALR_AGENT_SINGLE"], upper(name))
    ])
    error_message = "agent_environment cannot set SCALR_AGENT_TOKEN or SCALR_AGENT_SINGLE. The module sets them."
  }

  validation {
    condition = (var.tls == null && var.tls_key_vault == null) || alltrue([
      for name in keys(var.agent_environment) :
      !can(regex("^SCALR_(AGENT_)?TLS_(CERT|KEY)(_FILE)?$", upper(name)))
    ])
    error_message = "With agent mTLS, agent_environment cannot set the SCALR_AGENT_TLS_* options or their SCALR_TLS_* names. The module sets them."
  }
}

variable "launcher_version" {
  description = "Launcher version reported to Scalr in the Scalr-Launcher-Version response header"
  type        = string
}

variable "tls" {
  description = "PEM client certificate and private key for agent mTLS, stored as job secrets"
  type = object({
    cert = string
    key  = string
  })
  default   = null
  sensitive = true
}

variable "log_analytics_workspace_id" {
  description = "Resource ID of the Log Analytics workspace for agent logs. If unset, logs are available only while the job runs"
  type        = string
  default     = null
}

variable "tls_key_vault" {
  description = "Versionless Key Vault secret IDs of the PEM client certificate and private key, and the resource ID of their vault"
  type = object({
    cert_secret_id = string
    key_secret_id  = string
    key_vault_id   = string
  })
  default = null
}
