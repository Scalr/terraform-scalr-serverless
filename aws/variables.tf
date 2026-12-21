variable "api_gateway_name" {
  description = "API Gateway REST API name"
  type        = string
  default     = "scalr-agent-pool-api"
}

variable "api_gateway_environment" {
  description = "API Gateway stage name"
  type        = string
  default     = "prod"
}

variable "agent_pool_name" {
  description = "Scalr agent pool name"
  type        = string
  default     = "webhook-agent-pool"
}

variable "allow_all_ingress" {
  description = "Accept webhooks from any IP address instead of the Scalr IP allowlist. Use only for testing"
  type        = bool
  default     = false
}

variable "ecs_security_group_name" {
  type        = string
  description = "Security group name of the ECS tasks"
  default     = "scalr-agent-ecs-tasks"
}

variable "ecs_cluster_name" {
  type        = string
  description = "ECS cluster name"
  default     = "scalr-agent-pool-cluster"
}

variable "ecs_task_name" {
  type        = string
  description = "ECS task definition family and agent container name"
  default     = "scalr-agent-run"
}

variable "ecs_limit_cpu" {
  type        = number
  description = "ECS task CPU units (1024 = 1 vCPU)"
  default     = 4096
}

variable "ecs_limit_memory" {
  type        = number
  description = "ECS task memory (MB). With 4 vCPU, Fargate accepts 8192 to 30720"
  default     = 8192
}

variable "agent_image_registry" {
  type        = string
  description = "Agent image repository, such as `scalr/agent`. Prefix it with the registry host for a registry other than Docker Hub, such as `ghcr.io/acme/agent`. Set `agent_image_tag` or `agent_image_digest` separately"
  default     = "scalr/agent"

  validation {
    condition     = !can(regex("(:[^/]*|@.*)$", var.agent_image_registry))
    error_message = "Set the repository in agent_image_registry and the tag or digest in agent_image_tag or agent_image_digest."
  }
}

variable "agent_image_tag" {
  type        = string
  description = "Agent image tag, such as `x.y.z`. With `latest`, each task pulls the newest agent. See the versioning policy in the README"
  default     = "latest"

  validation {
    condition     = can(regex("^[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}$", var.agent_image_tag))
    error_message = "agent_image_tag must be an image tag, such as x.y.z or latest."
  }

  # Only a version tag, such as 1.17.0 or v1.17.0-rc1, can be checked. Other tags and a digest pass.
  validation {
    condition = (
      var.agent_image_digest != null ||
      !(var.scalr_agent_mtls_enabled || nonsensitive(var.scalr_agent_tls != null) || var.scalr_agent_tls_secrets != null) ||
      try(
        tonumber(regex("^v?([0-9]+)\\.([0-9]+)(\\.[0-9]+)?(-[0-9A-Za-z.-]+)?$", var.agent_image_tag)[0]) * 1000 +
        tonumber(regex("^v?([0-9]+)\\.([0-9]+)(\\.[0-9]+)?(-[0-9A-Za-z.-]+)?$", var.agent_image_tag)[1]) >= 1017,
        true,
      )
    )
    error_message = "For agent mTLS, set agent_image_tag to 1.17.0 or later."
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

variable "lambda_function_name" {
  type        = string
  description = "Lambda function name. Its IAM role and policy names start with it"
  default     = "scalr-agent"
}

variable "lambda_handler" {
  type        = string
  description = "Lambda handler"
  default     = "lambda_function.lambda_handler"
}

variable "lambda_runtime" {
  type        = string
  description = "Lambda Python runtime. The handler requires `python3.11` or later"
  default     = "python3.13"
}

variable "lambda_timeout" {
  type        = number
  description = "Lambda timeout (seconds)"
  default     = 30
}

variable "lambda_memory_size" {
  type        = number
  description = "Lambda memory (MB)"
  default     = 128
}

variable "vpc_name" {
  type        = string
  description = "VPC name. The network and cache resource names start with it"
  default     = "scalr-agent"
}

variable "ecs_task_stop_timeout" {
  type        = number
  description = "Seconds ECS waits for the agent to stop before it kills the container"
  default     = 120
}

variable "agent_environment" {
  type        = map(string)
  description = "Extra environment variables for the agent container, such as [agent options](https://docs.scalr.io/docs/configuration). The values are stored in plain text. See [Agent configuration](#agent-configuration)"
  default     = {}

  validation {
    condition = (
      !(var.scalr_agent_mtls_enabled || nonsensitive(var.scalr_agent_tls != null) || var.scalr_agent_tls_secrets != null) ||
      # The agent reads its options regardless of case.
      alltrue([
        for name, value in var.agent_environment :
        upper(name) != "SCALR_URL" || can(regex("^https://[a-z0-9-]+(\\.[a-z0-9-]+)*\\.mtls(\\.[a-z0-9-]+)+(:[0-9]+)?/?$", lower(value)))
      ])
    )
    error_message = "With agent mTLS, remove SCALR_URL from agent_environment or set it to your account's mTLS URL, such as https://<account>.mtls.scalr.io."
  }
}

variable "scalr_url" {
  description = "Scalr URL for the agent. Without mTLS, the default is `https://<account>.scalr.io`. With mTLS, leave this unset or specify your account's mTLS URL"
  type        = string
  default     = null

  validation {
    condition = (
      var.scalr_url == null ||
      !(var.scalr_agent_mtls_enabled || nonsensitive(var.scalr_agent_tls != null) || var.scalr_agent_tls_secrets != null) ||
      can(regex("^https://[a-z0-9-]+(\\.[a-z0-9-]+)*\\.mtls(\\.[a-z0-9-]+)+(:[0-9]+)?/?$", lower(var.scalr_url)))
    )
    error_message = "With agent mTLS, leave scalr_url unset or set it to your account's mTLS URL, such as https://<account>.mtls.scalr.io."
  }
}

variable "scalr_agent_cache_enabled" {
  type        = bool
  description = "Keep the agent cache on a persistent volume shared by all runs of the pool. See [Cache persistence](#cache-persistence)"
  default     = false
}

variable "scalr_agent_cache_throughput_mode" {
  type        = string
  description = "EFS [throughput mode](https://docs.aws.amazon.com/efs/latest/ug/performance.html#throughput-modes) of the agent cache: `elastic`, `bursting`, or `provisioned`"
  default     = "elastic"

  validation {
    condition     = contains(["elastic", "bursting", "provisioned"], var.scalr_agent_cache_throughput_mode)
    error_message = "The scalr_agent_cache_throughput_mode must be elastic, bursting, or provisioned."
  }
}

variable "scalr_agent_cache_provisioned_throughput" {
  type        = number
  description = "EFS throughput of the agent cache in MiB/s. Required with the `provisioned` mode"
  default     = null

  validation {
    condition     = var.scalr_agent_cache_provisioned_throughput == null || try(var.scalr_agent_cache_provisioned_throughput >= 1, false)
    error_message = "The scalr_agent_cache_provisioned_throughput must be at least 1 MiB/s."
  }
}

variable "scalr_agent_tls" {
  type = object({
    cert = string
    key  = string
  })
  description = "PEM client certificate and private key for [agent mTLS](#agent-mtls). The module stores them in Secrets Manager. They are also kept in the Terraform state"
  default     = null
  sensitive   = true

  validation {
    condition     = var.scalr_agent_tls == null || var.scalr_agent_tls_secrets == null
    error_message = "Set either scalr_agent_tls or scalr_agent_tls_secrets, not both."
  }

  validation {
    condition = var.scalr_agent_tls == null || try(
      trimspace(var.scalr_agent_tls.cert) != "" &&
      trimspace(var.scalr_agent_tls.key) != "",
      false,
    )
    error_message = "Set both the cert and the key of scalr_agent_tls."
  }
}

variable "scalr_agent_tls_secrets" {
  type = object({
    cert_secret_arn = string
    key_secret_arn  = string
    kms_key_arn     = optional(string)
  })
  description = "Existing Secrets Manager secrets with the PEM client certificate and private key for [agent mTLS](#agent-mtls), and the customer-managed KMS key that encrypts them, if any. Agents started after a secret changes use the new value"
  default     = null

  validation {
    condition = var.scalr_agent_tls_secrets == null || try(
      trimspace(var.scalr_agent_tls_secrets.cert_secret_arn) != "" &&
      trimspace(var.scalr_agent_tls_secrets.key_secret_arn) != "",
      false,
    )
    error_message = "Set both cert_secret_arn and key_secret_arn of scalr_agent_tls_secrets."
  }
}

variable "scalr_agent_mtls_enabled" {
  type        = bool
  description = "Require an mTLS client certificate from the agents of the pool, and issue one for them in the same apply. See [Agent mTLS](#agent-mtls)"
  default     = false

  validation {
    condition     = !var.scalr_agent_mtls_enabled || (var.scalr_agent_tls == null && var.scalr_agent_tls_secrets == null)
    error_message = "scalr_agent_mtls_enabled issues the certificate. Do not set scalr_agent_tls or scalr_agent_tls_secrets with it."
  }
}

variable "scalr_agent_mtls_certificate_validity_days" {
  type        = number
  description = "Validity period in whole days (2 to 730) for certificates issued when `scalr_agent_mtls_enabled` is true. Changing this value replaces the certificate and key"
  default     = 90
  nullable    = false

  # A one-day certificate would have less than the default 24-hour minimum left at signing.
  validation {
    condition = (
      var.scalr_agent_mtls_certificate_validity_days >= 2 &&
      var.scalr_agent_mtls_certificate_validity_days <= 730 &&
      var.scalr_agent_mtls_certificate_validity_days % 1 == 0
    )
    error_message = "scalr_agent_mtls_certificate_validity_days must be a whole number from 2 to 730."
  }
}
