output "agent_pool_id" {
  description = "Scalr agent pool ID"
  value       = module.agent_pool.agent_pool_id
}

output "agent_token" {
  description = "Scalr agent token"
  value       = module.agent_pool.agent_token
  sensitive   = true
}

output "webhook_url" {
  description = "API Gateway endpoint URL"
  value       = module.api_gateway.url
}

output "api_key" {
  description = "API key for webhook authentication"
  value       = module.api_gateway.api_key
  sensitive   = true
}

output "scalr_allowed_ips" {
  description = "Scalr IP addresses that the API Gateway policy allows"
  value       = module.scalr_ips.allowed_ips
}
