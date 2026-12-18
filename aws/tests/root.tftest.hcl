# Plan-only tests of the root configuration with mocked providers: no AWS or Scalr credentials needed.

mock_provider "aws" {
  mock_data "aws_availability_zones" {
    defaults = { names = ["us-east-1a", "us-east-1b"] }
  }

  mock_resource "aws_api_gateway_rest_api" {
    defaults = { execution_arn = "arn:aws:execute-api:us-east-1:123456789012:mock" }
  }

  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::123456789012:role/mock" }
  }

  mock_data "aws_iam_policy_document" {
    defaults = { json = "{}" }
  }
}
mock_provider "http" {}
mock_provider "archive" {}

mock_provider "scalr" {
  mock_data "scalr_current_account" {
    defaults = { id = "acc-mock", name = "example" }
  }
}

run "agent_mtls_accepts_either_values_or_secrets" {
  command = plan

  variables {
    scalr_agent_tls = { cert = "client-cert-pem", key = "client-key-pem" }
    scalr_agent_tls_secrets = {
      cert_secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:agent-cert-AbCdEf"
      key_secret_arn  = "arn:aws:secretsmanager:us-east-1:123456789012:secret:agent-key-AbCdEf"
    }
  }

  expect_failures = [var.scalr_agent_tls]
}

run "agent_mtls_requires_both_secrets" {
  command = plan

  variables {
    scalr_agent_tls_secrets = {
      cert_secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:agent-cert-AbCdEf"
      key_secret_arn  = null
    }
  }

  expect_failures = [var.scalr_agent_tls_secrets]
}

# The module-issued certificate and key are unknown until apply.
run "agent_mtls_plans_with_a_module_issued_certificate" {
  command = plan

  variables {
    scalr_agent_mtls_enabled = true
  }
}
