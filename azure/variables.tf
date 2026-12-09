variable "azure_location" {
  description = "Azure region"
  type        = string
  default     = "eastus"
}

variable "resource_group_name" {
  description = "Resource group name"
  type        = string
  default     = "scalr-serverless-rg"
}

variable "name_prefix" {
  description = "Prefix for all resource names. API Management, the registry, and the storage account need names that are unique across Azure"
  type        = string
  default     = "scalr-agent"
}

variable "agent_pool_name" {
  description = "Scalr agent pool name"
  type        = string
  default     = "azure-serverless"
}

variable "agent_image_registry" {
  type        = string
  description = "Agent image repository, such as `scalr/agent`. Prefix it with the registry host for a registry other than Docker Hub, such as `ghcr.io/acme/agent`. Set the tag with `agent_image_tag`. The registry must allow anonymous pulls"
  default     = "scalr/agent"

  validation {
    condition     = !can(regex("(:[^/]*|@.*)$", var.agent_image_registry))
    error_message = "Set agent_image_registry without a tag or digest, and the tag with agent_image_tag."
  }
}

variable "agent_image_tag" {
  type        = string
  description = "Agent image tag, such as `x.y.z`. With `latest`, the first apply of each day imports the image again. See the versioning policy in the README"
  default     = "latest"

  validation {
    condition     = can(regex("^[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}$", var.agent_image_tag))
    error_message = "agent_image_tag must be an image tag, such as x.y.z or latest."
  }
}

variable "container_cpu" {
  description = "CPU cores per job execution"
  type        = number
  default     = 4
}

variable "container_memory_gb" {
  description = "Memory (GB) per job execution. Container Apps requires 2 GB per CPU core"
  type        = number
  default     = 8
}

variable "job_timeout" {
  description = "Seconds a job execution can run before Container Apps stops it"
  type        = number
  default     = 3600
}

variable "agent_environment" {
  type        = map(string)
  description = "Extra environment variables for the agent container, such as [agent options](https://docs.scalr.io/docs/configuration). The values are stored in plain text. See [Agent configuration](#agent-configuration)"
  default     = {}
}

variable "scalr_url" {
  description = "Scalr URL the agent connects to. Set it when Scalr is not at `https://<account>.scalr.io`"
  type        = string
  default     = null
}

variable "scalr_agent_cache_enabled" {
  type        = bool
  description = "Keep the agent cache on a persistent volume shared by all runs of the pool. See [Cache persistence](#cache-persistence)"
  default     = false
}

variable "scalr_agent_cache_access_tier" {
  type        = string
  description = "[Access tier](https://learn.microsoft.com/azure/storage/files/understanding-billing) of the agent cache share: `TransactionOptimized`, `Hot`, or `Cool`"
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
