variable "name" {
  description = "Name prefix for storage resources"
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

variable "share_access_tier" {
  description = "Access tier of the cache share: TransactionOptimized, Hot, or Cool"
  type        = string
}

variable "share_quota_gb" {
  description = "Size limit of the cache share in GiB"
  type        = number
}
