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
  description = "Agent image repository, such as `scalr/agent`. Prefix it with the registry host for a registry other than Docker Hub, such as `ghcr.io/acme/agent`. Set `agent_image_tag` or `agent_image_digest` separately. Set `docker_hub_credentials` to authenticate with Docker Hub"
  default     = "scalr/agent"

  validation {
    condition     = !can(regex("(:[^/]*|@.*)$", var.agent_image_registry))
    error_message = "Set the repository in agent_image_registry and the tag or digest in agent_image_tag or agent_image_digest."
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

variable "agent_image_digest" {
  type        = string
  description = "Agent image digest (`sha256:` and 64 lowercase hex digits). Overrides `agent_image_tag`"
  default     = null

  validation {
    condition     = var.agent_image_digest == null || can(regex("^sha256:[0-9a-f]{64}$", var.agent_image_digest))
    error_message = "agent_image_digest must be sha256: followed by 64 lowercase hexadecimal digits."
  }
}

variable "docker_hub_credentials" {
  type = object({
    username = string
    token    = string
  })
  description = "Docker Hub username and read-only access token for the [agent image](#agent-image) import. Other registries always use anonymous pulls"
  default     = null
  sensitive   = true

  validation {
    condition = var.docker_hub_credentials == null || (
      try(trimspace(var.docker_hub_credentials.username), "") != "" &&
      try(trimspace(var.docker_hub_credentials.token), "") != ""
    )
    error_message = "Set both the username and the token of docker_hub_credentials."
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
  description = "Scalr URL the agent connects to. Defaults to `https://<account>.scalr.io` without mTLS. With mTLS, the agent uses the host from its pool token"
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

variable "scalr_agent_tls" {
  type = object({
    cert = string
    key  = string
  })
  description = "PEM client certificate and private key for [agent mTLS](#agent-mtls). The module stores them as job secrets. They are also kept in the Terraform state"
  default     = null
  sensitive   = true

  validation {
    condition     = var.scalr_agent_tls == null || var.scalr_agent_tls_key_vault == null
    error_message = "Set either scalr_agent_tls or scalr_agent_tls_key_vault, not both."
  }

  validation {
    condition     = var.scalr_agent_tls == null || (try(trimspace(var.scalr_agent_tls.cert), "") != "" && try(trimspace(var.scalr_agent_tls.key), "") != "")
    error_message = "Set both the cert and the key of scalr_agent_tls."
  }
}

variable "scalr_agent_tls_key_vault" {
  type = object({
    cert_secret_id = string
    key_secret_id  = string
    key_vault_id   = string
  })
  description = "Versionless IDs of existing Key Vault secrets with the PEM client certificate and private key for [agent mTLS](#agent-mtls), and the resource ID of their vault. The vault must use Azure RBAC. Agents started after a secret changes use the new value"
  default     = null

  validation {
    condition     = var.scalr_agent_tls_key_vault == null || (try(trimspace(var.scalr_agent_tls_key_vault.cert_secret_id), "") != "" && try(trimspace(var.scalr_agent_tls_key_vault.key_secret_id), "") != "" && try(trimspace(var.scalr_agent_tls_key_vault.key_vault_id), "") != "")
    error_message = "Set cert_secret_id, key_secret_id and key_vault_id of scalr_agent_tls_key_vault."
  }

  # The role assignments take the vault from key_vault_id, and the job reads the secret IDs.
  validation {
    condition = var.scalr_agent_tls_key_vault == null || try(alltrue([
      for id in [var.scalr_agent_tls_key_vault.cert_secret_id, var.scalr_agent_tls_key_vault.key_secret_id] :
      can(regex("^https://${lower(regex("/vaults/([^/]+)/?$", var.scalr_agent_tls_key_vault.key_vault_id)[0])}\\.[^/]+/secrets/[^/]+/?$", lower(id)))
    ]), false)
    error_message = "cert_secret_id and key_secret_id of scalr_agent_tls_key_vault must be versionless IDs of secrets in the key_vault_id vault, such as https://<vault>.vault.azure.net/secrets/<name>."
  }
}

variable "scalr_agent_mtls_enabled" {
  type        = bool
  description = "Require an mTLS client certificate from the agents of the pool, and issue one for them in the same apply. See [Agent mTLS](#agent-mtls)"
  default     = false

  validation {
    condition     = !var.scalr_agent_mtls_enabled || (var.scalr_agent_tls == null && var.scalr_agent_tls_key_vault == null)
    error_message = "scalr_agent_mtls_enabled issues the certificate. Do not set scalr_agent_tls or scalr_agent_tls_key_vault with it."
  }
}
