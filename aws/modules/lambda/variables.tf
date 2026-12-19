variable "subnet_ids" {
  description = "List of subnet IDs for the Fargate task"
  type        = list(string)
}

variable "cluster_name" {
  description = "Name of the ECS cluster"
  type        = string
}

variable "task_definition" {
  description = "Family of the agent task definition. ECS runs its latest active revision"
  type        = string
}

variable "task_role_arns" {
  description = "ARNs of the roles in the agent task definition. The function can pass only these to ECS"
  type        = list(string)
}

variable "container_name" {
  description = "Name of the agent container in the ECS task definition"
  type        = string
}

variable "security_group_id" {
  description = "ID of the security group for the Fargate task"
  type        = string
}

variable "function_name" {
  description = "Name of the Lambda function"
  type        = string
}

variable "source_file" {
  type        = string
  description = "Path to the handler source file of the function"
}

variable "handler" {
  description = "Handler for the Lambda function"
  type        = string
}

variable "runtime" {
  description = "Lambda Python runtime, python3.11 or later"
  type        = string

  # The handler uses typing features from Python 3.11.
  validation {
    condition     = can(regex("^python3\\.(1[1-9]|[2-9][0-9])$", var.runtime))
    error_message = "The Lambda runtime must be python3.11 or later."
  }
}

variable "timeout" {
  description = "Timeout for the Lambda function in seconds"
  type        = number
}

variable "memory_size" {
  description = "Memory size for the Lambda function in MB"
  type        = number
}
