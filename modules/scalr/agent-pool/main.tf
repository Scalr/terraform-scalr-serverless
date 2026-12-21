terraform {
  required_providers {
    scalr = {
      source  = "scalr/scalr"
      version = "~> 3.23"
    }
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.0"
    }
    time = {
      source  = "hashicorp/time"
      version = "~> 0.5"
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

# With agent mTLS, the pool requires a client certificate signed by Scalr for that pool. It stays on
# when the certificate source changes.
resource "scalr_agent_pool_mtls_enforcement" "webhook" {
  count         = var.mtls_enforced ? 1 : 0
  agent_pool_id = scalr_agent_pool.webhook.id

  # The token without mTLS must point to the regular host, so it is created before enforcement.
  # A certificate the module issues must exist first: if signing fails, the agents keep connecting
  # without mTLS.
  depends_on = [scalr_agent_pool_token.webhook, scalr_agent_pool_mtls_certificate.agent]
}

locals {
  mtls_certificate_validity_hours = var.mtls_certificate_validity_days * 24
}

resource "time_rotating" "agent_certificate" {
  count = var.mtls_issue_certificate ? 1 : 0

  # Minutes keep the 70% threshold exact for any whole number of days.
  rotation_minutes = local.mtls_certificate_validity_hours * 60 * 0.7

  # Restart the period on a lifetime change. Existing 90-day certificates have no triggers.
  triggers = var.mtls_certificate_validity_days == 90 ? null : {
    validity_days = var.mtls_certificate_validity_days
  }
}

# The time provider drops an ended period from the state, which replace_triggered_by cannot follow.
# This resource stays and changes when a new period starts.
resource "terraform_data" "agent_certificate_period" {
  count = var.mtls_issue_certificate ? 1 : 0
  input = time_rotating.agent_certificate[0].rfc3339
}

# A renewed certificate gets a new key, so a key whose certificate was revoked is never signed again.
resource "tls_private_key" "agent" {
  count       = var.mtls_issue_certificate ? 1 : 0
  algorithm   = "ECDSA"
  ecdsa_curve = "P256"

  lifecycle {
    replace_triggered_by = [terraform_data.agent_certificate_period[count.index]]
  }
}

resource "tls_cert_request" "agent" {
  count           = var.mtls_issue_certificate ? 1 : 0
  private_key_pem = tls_private_key.agent[0].private_key_pem

  subject {
    common_name = "agent-pool"
  }
}

resource "scalr_agent_pool_mtls_certificate" "agent" {
  count           = var.mtls_issue_certificate ? 1 : 0
  agent_pool_id   = scalr_agent_pool.webhook.id
  csr_pem         = tls_cert_request.agent[0].cert_request_pem
  not_valid_after = timeadd(time_rotating.agent_certificate[0].rfc3339, "${local.mtls_certificate_validity_hours}h")

  # Keeps the old certificate active if signing the new one fails.
  lifecycle {
    create_before_destroy = true
  }
}

# The token holds the host the agent connects to, set when it is created: the mTLS host of the
# account only after enforcement is turned on. The token without mTLS lives as long as the pool, so
# turning mTLS on or off never deletes a working token. The mTLS token is created after enforcement.
resource "scalr_agent_pool_token" "webhook" {
  agent_pool_id = scalr_agent_pool.webhook.id
  description   = "Token for Scalr webhook agent"
}

resource "scalr_agent_pool_token" "mtls" {
  count         = var.mtls_enforced ? 1 : 0
  agent_pool_id = scalr_agent_pool_mtls_enforcement.webhook[0].agent_pool_id
  description   = "Token for Scalr webhook agent with mTLS"
}
