variable "name" {
  description = "Name prefix for the cache resources, such as the VPC name"
  type        = string
}

variable "vpc_id" {
  description = "VPC ID where EFS will be created"
  type        = string
}

variable "task_security_group_id" {
  description = "Security group of the agent tasks that mount the cache"
  type        = string
}

variable "subnet_ids" {
  description = "List of subnet IDs for EFS mount targets"
  type        = list(string)
}

variable "throughput_mode" {
  description = "EFS throughput mode: elastic, bursting, or provisioned"
  type        = string
}

variable "provisioned_throughput" {
  description = "EFS throughput in MiB/s for the provisioned throughput mode"
  type        = number
  default     = null
}
