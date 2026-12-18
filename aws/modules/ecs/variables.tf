variable "vpc_id" {
  description = "VPC ID where the ECS cluster will be created"
  type        = string
}

variable "allow_all_ingress" {
  description = "Whether to allow all ingress traffic"
  type        = bool
}

variable "security_group_name" {
  type        = string
  description = "AWS Security Group name"
}

variable "cluster_name" {
  type        = string
  description = "Name of the ECS cluster"
}

variable "task_name" {
  type        = string
  description = "Name of the ECS task"
}

variable "image" {
  type        = string
  description = "ECS container image"
}

variable "scalr_url" {
  description = "Scalr URL the agent connects to. Without it, the agent takes the URL from its token"
  type        = string
  default     = null
}

variable "scalr_agent_token" {
  type      = string
  sensitive = true
}

variable "limit_cpu" {
  type        = number
  description = "The hard limit for the cpu unit used by the task"
}

variable "limit_memory" {
  type        = number
  description = "The hard limit for the memory used by the task"
}

variable "efs_file_system_id" {
  type        = string
  description = "EFS file system ID for persistent storage"
  default     = null
}

variable "scalr_agent_cache_access_point_id" {
  type        = string
  description = "EFS access point ID for Terraform cache"
  default     = null
}

variable "task_stop_timeout" {
  type        = number
  description = "Time to wait for the task to stop gracefully before force-killing (in seconds)"
}

variable "agent_environment" {
  type        = map(string)
  description = "Extra environment variables for the agent container, such as SCALR_AGENT_* options. Values are not secret"

  validation {
    condition     = length(setintersection([for name in keys(var.agent_environment) : upper(name)], ["SCALR_AGENT_TOKEN", "SCALR_AGENT_SINGLE"])) == 0
    error_message = "agent_environment cannot set SCALR_AGENT_TOKEN or SCALR_AGENT_SINGLE. The module sets them."
  }

  validation {
    condition     = (var.tls == null && var.tls_secrets == null) || length(setintersection([for name in keys(var.agent_environment) : upper(name)], ["SCALR_AGENT_TLS_CERT", "SCALR_AGENT_TLS_KEY", "SCALR_AGENT_TLS_CERT_FILE", "SCALR_AGENT_TLS_KEY_FILE", "SCALR_TLS_CERT", "SCALR_TLS_KEY", "SCALR_TLS_CERT_FILE", "SCALR_TLS_KEY_FILE"])) == 0
    error_message = "With agent mTLS, agent_environment cannot set the SCALR_AGENT_TLS_* options or their SCALR_TLS_* names. The module sets them."
  }
}

variable "tls" {
  type = object({
    cert = string
    key  = string
  })
  description = "PEM client certificate and private key for agent mTLS. The module stores them in Secrets Manager"
  default     = null
  sensitive   = true
}

variable "tls_secrets" {
  type = object({
    cert_secret_arn = string
    key_secret_arn  = string
    kms_key_arn     = optional(string)
  })
  description = "Existing Secrets Manager secrets with the PEM client certificate and private key for agent mTLS"
  default     = null
}
