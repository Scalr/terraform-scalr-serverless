variable "agent_pool_name" {
  description = "Name of the agent pool"
  type        = string
  default     = "webhook-agent-pool"
}

variable "scalr_url" {
  description = "Override the default Scalr account URL or the host from the mTLS token"
  type        = string
  default     = null
}

# Future inputs for API Gateway integration
variable "webhook_url" {
  type        = string
  description = "API Gateway webhook URL (optional, for future integration)"
  default     = null
}

variable "webhook_headers" {
  type = list(object({
    name      = string
    value     = string
    sensitive = bool
  }))
  description = "Headers for webhook requests with sensitivity control"
  default     = []
  sensitive   = true
}

variable "mtls_enforced" {
  description = "Require an mTLS client certificate from the agents of the pool"
  type        = bool
  default     = false
}

variable "mtls_issue_certificate" {
  description = "Issue an mTLS client certificate for the agents of the pool"
  type        = bool
  default     = false

  validation {
    condition     = !var.mtls_issue_certificate || var.mtls_enforced
    error_message = "mtls_issue_certificate needs mtls_enforced."
  }
}

variable "mtls_certificate_validity_days" {
  description = "Validity period in days for the client certificate issued by this module"
  type        = number
  default     = 90
  nullable    = false
}
