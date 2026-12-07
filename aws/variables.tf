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

variable "ecs_image" {
  type        = string
  description = "Agent container image"
  default     = "scalr/agent:latest"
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
