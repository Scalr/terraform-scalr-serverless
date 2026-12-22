output "agent_pool_id" {
  description = "The ID of the Scalr agent pool"
  value       = scalr_agent_pool.webhook.id
}

output "agent_token" {
  description = "The token for the Scalr agent"
  value       = var.mtls_enforced ? scalr_agent_pool_token.mtls[0].token : scalr_agent_pool_token.webhook.token
  sensitive   = true
}

output "scalr_url" {
  description = "The URL to set in SCALR_URL, or null to use the host from the mTLS token"
  value = var.mtls_enforced ? var.scalr_url : coalesce(
    var.scalr_url, "https://${data.scalr_current_account.this.name}.scalr.io"
  )
}

output "tls" {
  description = "The PEM client certificate and private key the module issued for the agents"
  value = var.mtls_issue_certificate ? {
    cert = scalr_agent_pool_mtls_certificate.agent[0].certificate_pem
    key  = tls_private_key.agent[0].private_key_pem
  } : null
  sensitive = true
}
