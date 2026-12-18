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

run "agent_mtls_plans_with_a_module_issued_certificate" {
  command = plan

  variables {
    scalr_agent_mtls_enabled = true
  }
}

run "cache_allows_the_agent_task_security_group" {
  command = plan

  variables {
    scalr_agent_cache_enabled = true
  }

  assert {
    condition     = length(module.efs) == 1
    error_message = "Enabling the cache must plan EFS alongside the ECS task security group."
  }
}

run "agent_image_pinned_by_digest" {
  command = plan

  variables {
    agent_image_digest = "sha256:${sha256("agent")}"
  }

  assert {
    condition     = local.agent_image == "scalr/agent@${var.agent_image_digest}"
    error_message = "Use the pinned image digest without appending the default tag."
  }
}

run "agent_image_rejects_incomplete_digest" {
  command = plan

  variables {
    agent_image_digest = "sha256:abcd"
  }

  expect_failures = [var.agent_image_digest]
}
