terraform {
  required_providers {
    scalr = {
      source = "scalr/scalr"
      # TODO: set the next provider release as the minimum version. It adds
      # scalr_agent_pool_mtls_enforcement and scalr_agent_pool_mtls_certificate, SCALRCORE-42466.
    }
    tls = {
      source = "hashicorp/tls"
    }
  }
}

data "scalr_current_account" "this" {}

resource "scalr_agent_pool" "webhook" {
  name = var.agent_pool_name

  api_gateway_url = var.webhook_url

  dynamic "header" {
    for_each = var.webhook_url != null ? var.webhook_headers : []
    content {
      name      = header.value.name
      value     = header.value.value
      sensitive = header.value.sensitive
    }
  }
}

# With agent mTLS, the pool requires a client certificate signed by Scalr for that pool.
resource "scalr_agent_pool_mtls_enforcement" "webhook" {
  count         = var.mtls_enabled ? 1 : 0
  agent_pool_id = scalr_agent_pool.webhook.id
}

resource "tls_private_key" "agent" {
  count       = var.mtls_enabled ? 1 : 0
  algorithm   = "ECDSA"
  ecdsa_curve = "P256"
}

resource "tls_cert_request" "agent" {
  count           = var.mtls_enabled ? 1 : 0
  private_key_pem = tls_private_key.agent[0].private_key_pem

  subject {
    common_name = "agent-pool"
  }
}

resource "scalr_agent_pool_mtls_certificate" "agent" {
  count         = var.mtls_enabled ? 1 : 0
  agent_pool_id = scalr_agent_pool_mtls_enforcement.webhook[0].agent_pool_id
  csr_pem       = tls_cert_request.agent[0].cert_request_pem
}

resource "scalr_agent_pool_token" "webhook" {
  # With mTLS, a token created after enforcement points the agent to the mTLS host of the account.
  agent_pool_id = var.mtls_enabled ? scalr_agent_pool_mtls_enforcement.webhook[0].agent_pool_id : scalr_agent_pool.webhook.id
  description   = "Token for Scalr webhook agent"
}

locals {
  scalr_url = coalesce(var.scalr_url, "https://${data.scalr_current_account.this.name}.scalr.io")
}
