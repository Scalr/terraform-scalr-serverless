variable "name" {
  description = "Name prefix for the container registry"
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

variable "source_image" {
  description = "Image to import, with the registry host and a tag or digest, such as docker.io/scalr/agent:latest"
  type        = string
}

variable "source_credentials" {
  type = object({
    username = string
    token    = string
  })
  description = "Credentials for the source registry during import"
  default     = null
  sensitive   = true
}

variable "refresh_key" {
  description = "A change of this value imports the image again"
  type        = string
}
