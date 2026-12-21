# Tests of the shared agent pool module with a mocked Scalr provider: no Scalr credentials needed. The
# runs share one state, so each run starts from the state of the run before it.

mock_provider "scalr" {
  mock_data "scalr_current_account" {
    defaults = { id = "acc-mock", name = "example" }
  }
}

override_resource {
  target = scalr_agent_pool_token.webhook
  values = { token = "regular-host-token" }
}

override_resource {
  target = scalr_agent_pool_token.mtls
  values = { token = "mtls-host-token" }
}

# The real tls provider runs locally, and the scalr provider checks the CSR it creates.

run "pool_without_mtls" {
  command = apply

  module {
    source = "../modules/scalr/agent-pool"
  }

  assert {
    condition     = output.agent_token == "regular-host-token" && output.scalr_url == "https://example.scalr.io"
    error_message = "A pool without mTLS must use the regular token and account URL."
  }

  assert {
    condition     = length(scalr_agent_pool_mtls_enforcement.webhook) == 0 && length(scalr_agent_pool_token.mtls) == 0
    error_message = "Without mTLS, the module must not turn on enforcement or create an mTLS token."
  }
}

run "turning_on_mtls_adds_an_mtls_token" {
  command = apply

  module {
    source = "../modules/scalr/agent-pool"
  }

  variables {
    mtls_enforced          = true
    mtls_issue_certificate = true
  }

  assert {
    condition     = output.scalr_url == null
    error_message = "With mTLS, leave the URL unset so the agent uses the host from the token."
  }

  assert {
    condition     = length(scalr_agent_pool_mtls_enforcement.webhook) == 1
    error_message = "With mTLS, the module must turn on enforcement."
  }

  # A token created before enforcement points the agent to the regular host. The existing token
  # stays, so a failed apply leaves the pool with a working token.
  assert {
    condition     = length(scalr_agent_pool_token.mtls) == 1 && output.agent_token == "mtls-host-token"
    error_message = "Enabling mTLS must give agents the new token for the mTLS host."
  }

  assert {
    condition     = scalr_agent_pool_mtls_certificate.agent[0].not_valid_after == timeadd(time_rotating.agent_certificate[0].rfc3339, "2160h")
    error_message = "The module must request a certificate that is valid for 90 days."
  }

  assert {
    condition     = scalr_agent_pool_mtls_certificate.agent[0].not_valid_after == timeadd(time_rotating.agent_certificate[0].rotation_rfc3339, "648h")
    error_message = "An apply after 70% of the certificate lifetime has passed must renew it."
  }
}

run "applying_again_keeps_the_key" {
  command = apply

  module {
    source = "../modules/scalr/agent-pool"
  }

  variables {
    mtls_enforced          = true
    mtls_issue_certificate = true
    issued_key             = run.turning_on_mtls_adds_an_mtls_token.tls.key
  }

  assert {
    condition     = output.tls.key == var.issued_key
    error_message = "An apply before the renewal period must keep the key and its certificate."
  }
}

# The mocked provider keeps the certificate of a changed CSR, so the run checks the key the next
# certificate is requested for. The real provider replaces the certificate when its CSR changes.
run "renewal_replaces_the_key_and_keeps_the_pool" {
  command = apply

  module {
    source = "../modules/scalr/agent-pool"
  }

  variables {
    mtls_enforced          = true
    mtls_issue_certificate = true
    issued_key             = run.applying_again_keeps_the_key.tls.key
    pool_id                = run.applying_again_keeps_the_key.agent_pool_id
    token                  = run.applying_again_keeps_the_key.agent_token
  }

  # What the first apply after the end of the period does.
  plan_options {
    replace = [time_rotating.agent_certificate[0]]
  }

  assert {
    condition     = output.tls.key != var.issued_key
    error_message = "A renewed certificate must get a new key: the old one can be compromised."
  }

  assert {
    condition     = scalr_agent_pool_mtls_certificate.agent[0].csr_pem == tls_cert_request.agent[0].cert_request_pem
    error_message = "The module must request the renewed certificate for the new key."
  }

  assert {
    condition     = output.agent_pool_id == var.pool_id && output.agent_token == var.token
    error_message = "A renewal must keep the pool and its token."
  }

  assert {
    condition     = length(scalr_agent_pool_mtls_enforcement.webhook) == 1
    error_message = "A renewal must keep mTLS enforcement on."
  }
}

run "changing_the_lifetime_renews_the_certificate" {
  command = apply

  module {
    source = "../modules/scalr/agent-pool"
  }

  variables {
    mtls_enforced                  = true
    mtls_issue_certificate         = true
    mtls_certificate_validity_days = 7
    issued_key                     = run.renewal_replaces_the_key_and_keeps_the_pool.tls.key
  }

  assert {
    condition     = output.tls.key != var.issued_key
    error_message = "Changing the certificate lifetime must issue a new key."
  }

  assert {
    condition     = scalr_agent_pool_mtls_certificate.agent[0].not_valid_after == timeadd(time_rotating.agent_certificate[0].rfc3339, "168h")
    error_message = "The replacement certificate must be valid for the requested seven days."
  }

  assert {
    condition     = time_rotating.agent_certificate[0].rotation_rfc3339 == timeadd(time_rotating.agent_certificate[0].rfc3339, "117h36m")
    error_message = "Renewal must start at 70% of the lifetime, even between whole hours."
  }
}

run "switching_to_an_own_certificate_keeps_enforcement" {
  command = apply

  module {
    source = "../modules/scalr/agent-pool"
  }

  variables {
    mtls_enforced          = true
    mtls_issue_certificate = false
    scalr_url              = "https://custom.mtls.scalr.io"
  }

  assert {
    condition     = output.scalr_url == "https://custom.mtls.scalr.io"
    error_message = "An explicit Scalr URL must take precedence over the host from the token."
  }

  assert {
    condition     = length(scalr_agent_pool_mtls_certificate.agent) == 0 && output.tls == null
    error_message = "With an own certificate, the module must not issue one."
  }

  assert {
    condition     = length(scalr_agent_pool_mtls_enforcement.webhook) == 1
    error_message = "Switching the certificate source must keep mTLS enforcement on."
  }

  assert {
    condition     = length(scalr_agent_pool_token.mtls) == 1 && output.agent_token == "mtls-host-token"
    error_message = "Switching the certificate source must keep the mTLS token."
  }
}

run "turning_off_mtls_removes_the_mtls_token" {
  command = apply

  module {
    source = "../modules/scalr/agent-pool"
  }

  assert {
    condition     = output.agent_token == "regular-host-token" && output.scalr_url == "https://example.scalr.io"
    error_message = "Disabling mTLS must restore the original token and account URL."
  }

  assert {
    condition     = length(scalr_agent_pool_mtls_enforcement.webhook) == 0
    error_message = "Without mTLS inputs, the module must turn enforcement off."
  }

  assert {
    condition     = length(scalr_agent_pool_token.mtls) == 0
    error_message = "Turning off mTLS must remove the token that points to the mTLS host."
  }
}
