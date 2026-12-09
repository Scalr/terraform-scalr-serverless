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
  description = "Image to import, with the registry host and the tag, such as docker.io/scalr/agent:latest"
  type        = string
}

variable "refresh_key" {
  description = "A change of this value imports the image again"
  type        = string
}
