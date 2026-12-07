variable "api_gateway_name" {
  type    = string
  default = "scalr-agent-pool-api"
}

variable "api_gateway_environment" {
  type    = string
  default = "prod"
}

variable "aws_region" {
  description = "AWS region"
  type        = string
  default     = "us-east-1"
}

variable "allow_all_ingress" {
  description = "Whether to allow all ingress traffic (overrides IP whitelist)"
  type        = bool
  default     = false
}

variable "ecs_security_group_name" {
  type        = string
  description = "AWS Security Group name"
  default     = "scalr-agent-ecs-tasks"
}

variable "ecs_cluster_name" {
  type        = string
  description = "Name of the ECS cluster"
  default     = "scalr-agent-pool-cluster"
}

variable "ecs_task_name" {
  type        = string
  description = "Name of the ECS task"
  default     = "scalr-agent-run"
}

variable "ecs_limit_cpu" {
  type        = number
  description = "The hard limit for the cpu unit used by the task"
  default     = 4096
}

variable "ecs_limit_memory" {
  type        = number
  description = "The hard limit for the memory used by the task"
  default     = 8192
}

variable "ecs_image" {
  type        = string
  description = "ECS container image"
  default     = "scalr/agent:latest"
}


variable "lambda_function_name" {
  type        = string
  description = "The name of the role to execute the function"
  default     = "scalr-agent"
}

variable "lambda_handler" {
  type        = string
  description = "Lambda handler"
  default     = "lambda_function.lambda_handler"
}

variable "lambda_runtime" {
  type        = string
  description = "Lambda Python runtime, python3.11 or later"
  default     = "python3.13"
}

variable "lambda_timeout" {
  type        = number
  description = "Lambda timeout"
  default     = 30
}

variable "lambda_memory_size" {
  type        = number
  description = "Lambda memory size"
  default     = 128
}

variable "vpc_name" {
  type        = string
  description = "VPC Network name"
  default     = "scalr-agent"
}

variable "ecs_task_stop_timeout" {
  type        = number
  description = "Time to wait for the ECS task to stop gracefully before force-killing (in seconds)"
  default     = 120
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

variable "scalr_agent_cache_throughput_mode" {
  type        = string
  description = "EFS throughput mode of the agent cache: elastic, bursting, or provisioned. See https://docs.aws.amazon.com/efs/latest/ug/performance.html#throughput-modes"
  default     = "elastic"

  validation {
    condition     = contains(["elastic", "bursting", "provisioned"], var.scalr_agent_cache_throughput_mode)
    error_message = "The scalr_agent_cache_throughput_mode must be elastic, bursting, or provisioned."
  }
}

variable "scalr_agent_cache_provisioned_throughput" {
  type        = number
  description = "EFS throughput of the agent cache in MiB/s. Required with the provisioned throughput mode"
  default     = null

  validation {
    condition     = var.scalr_agent_cache_provisioned_throughput == null || try(var.scalr_agent_cache_provisioned_throughput >= 1, false)
    error_message = "The scalr_agent_cache_provisioned_throughput must be at least 1 MiB/s."
  }
}
