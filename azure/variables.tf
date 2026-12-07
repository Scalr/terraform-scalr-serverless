variable "azure_location" {
  description = "Azure region for deployment"
  type        = string
  default     = "eastus"
}

variable "resource_group_name" {
  description = "Azure resource group name"
  type        = string
  default     = "scalr-serverless-rg"
}

variable "name_prefix" {
  description = "Prefix for Azure resource names"
  type        = string
  default     = "scalr-agent"
}

variable "agent_pool_name" {
  description = "Scalr serverless agent pool name"
  type        = string
  default     = "azure-serverless"
}

variable "container_image" {
  description = "Container image for on-demand Scalr agent runs"
  type        = string
  default     = "scalr/agent:latest"
}

variable "container_cpu" {
  description = "CPU cores for each agent container"
  type        = number
  default     = 4
}

variable "container_memory_gb" {
  description = "Memory in GB for each agent container"
  type        = number
  default     = 8
}

variable "job_timeout" {
  description = "Maximum run time per agent job in seconds"
  type        = number
  default     = 3600
}

variable "max_parallel_runs" {
  description = "Maximum number of parallel agent runs"
  type        = number
  default     = 10
}

variable "agent_environment" {
  type        = map(string)
  description = "Extra environment variables for the agent container, such as SCALR_AGENT_* options. Values are not secret"
  default     = {}
}

variable "scalr_url" {
  description = "Scalr URL the agent connects to, for a Scalr host other than <account>.scalr.io. Defaults to https://<account>.scalr.io"
  type        = string
  default     = null
}

variable "scalr_agent_cache_enabled" {
  type        = bool
  description = "Keep the agent cache (binaries, providers, and modules) on a persistent volume shared by all runs of the pool. Enable it only for workspaces that trust each other"
  default     = false
}

variable "scalr_agent_cache_access_tier" {
  type        = string
  description = "Access tier of the agent cache share: TransactionOptimized, Hot, or Cool. See https://learn.microsoft.com/azure/storage/files/understanding-billing"
  default     = "TransactionOptimized"

  validation {
    condition     = contains(["TransactionOptimized", "Hot", "Cool"], var.scalr_agent_cache_access_tier)
    error_message = "The scalr_agent_cache_access_tier must be TransactionOptimized, Hot, or Cool."
  }
}

variable "scalr_agent_cache_quota_gb" {
  type        = number
  description = "Size limit of the agent cache share in GiB"
  default     = 50

  validation {
    condition     = var.scalr_agent_cache_quota_gb >= 1 && var.scalr_agent_cache_quota_gb <= 5120
    error_message = "The scalr_agent_cache_quota_gb must be from 1 to 5120."
  }
}
