# Scalr Serverless Agent Pool

Product documentation: [Serverless agent pools](https://docs.scalr.io/docs/serverless-agents-pools).

This repository holds Terraform and OpenTofu configurations that deploy a Scalr serverless agent pool on **AWS** or **Azure**.

Each webhook from Scalr starts a container that executes one Terraform run and exits. No container runs while the pool is idle, so you pay only for the compute time of the runs.

## Contents

- [Architecture](#architecture)
- [Prerequisites](#prerequisites)
- [Quick start](#quick-start)
- [Upgrade](#upgrade)
- [Contributing](#contributing)
- [License](#license)

## Architecture

1. Scalr queues a Terraform run and sends a webhook to the configured endpoint.
2. The webhook endpoint authenticates the request: API Gateway checks the API key and the Scalr IP address on AWS, and API Management checks the subscription key on Azure.
3. The webhook endpoint starts a container with the Scalr agent in single-run mode (`SCALR_AGENT_SINGLE=true`): an ECS Fargate task on AWS, or a Container Apps Job execution on Azure. The run executes in that container, not in the endpoint.
4. The agent connects to Scalr, executes the run, and exits.
5. With `scalr_agent_cache_enabled = true`, a persistent cache keeps OpenTofu and Terraform binaries and providers between runs.

```mermaid
---
config:
  flowchart:
    nodeSpacing: 24
    rankSpacing: 24
    padding: 8
---
flowchart LR
    accTitle: Serverless agent pool request flow
    accDescr: Scalr sends a webhook to the webhook endpoint, API Gateway and Lambda on AWS or API Management on Azure. The endpoint authenticates the request and starts a single-run agent container, an ECS Fargate task on AWS or a Container Apps Job execution on Azure. With the cache enabled, the agent mounts a persistent cache, EFS on AWS or Azure Files on Azure. The agent connects back to Scalr to execute the run.
    scalr[Scalr] -- "webhook" --> gateway["Webhook endpoint<br/>authenticates request<br/><i>AWS: API Gateway and Lambda</i><br/><i>Azure: API Management</i>"]
    gateway -- "starts" --> agent["Agent container<br/>executes one run<br/><i>AWS: ECS Fargate task</i><br/><i>Azure: Container Apps Job</i>"]
    agent -- "mounts, if enabled" --> cache[("Optional persistent cache<br/>stores downloads<br/><i>AWS: EFS</i><br/><i>Azure: Azure Files</i>")]
    agent -. "connects back" .-> scalr
```

## Prerequisites

- Terraform 1.4 or later, or OpenTofu.
- A Scalr account, its ID, and an API token.
- The AWS CLI or the Azure CLI, authenticated to the target account.

## Quick start

Add the module of your platform to your configuration, then apply it. Replace `v0.1.0` with the latest tag from the [releases page](https://github.com/Scalr/terraform-scalr-serverless/releases). The platform guide covers every option, security, costs, and troubleshooting.

**AWS** ([guide](aws/README.md)): API Gateway and Lambda start each agent as an ECS Fargate task.

```hcl
provider "aws" {
  region = "us-east-1" # AWS region
}

module "scalr_serverless" {
  source = "git::https://github.com/Scalr/terraform-scalr-serverless.git//aws?ref=v0.1.0" # Pin a release tag

  agent_pool_name  = "aws-serverless" # Scalr pool name
  ecs_limit_cpu    = 4096             # CPU units per run, 1024 = 1 vCPU
  ecs_limit_memory = 8192             # Memory per run, MB

  agent_environment = { # Extra agent options
    SCALR_AGENT_NAME = "aws-serverless"
  }

  # scalr_agent_cache_enabled = true # Shared cache, one security perimeter only
}
```

**Azure** ([guide](azure/README.md)): API Management starts each agent as a Container Apps Job execution.

```hcl
provider "azurerm" {
  features {}                                  # Required by azurerm
  resource_provider_registrations = "extended" # Registers Microsoft.App
}

module "scalr_serverless" {
  source = "git::https://github.com/Scalr/terraform-scalr-serverless.git//azure?ref=v0.1.0" # Pin a release tag

  name_prefix         = "scalr-acme"       # Globally unique name prefix
  azure_location      = "eastus"           # Azure region
  agent_pool_name     = "azure-serverless" # Scalr pool name
  container_cpu       = 4                  # CPU cores per run
  container_memory_gb = 8                  # Memory per run, GB
  max_parallel_runs   = 10                 # Concurrent runs

  # scalr_agent_cache_enabled = true # Shared cache, one security perimeter only
}
```

Set the Scalr provider settings and apply. On Azure, also export `ARM_SUBSCRIPTION_ID`:

```shell
export SCALR_HOSTNAME=example.scalr.io SCALR_ACCOUNT_ID=acc-xxxxxxxx SCALR_TOKEN=<token>
tofu init && tofu apply
```

The apply creates the cloud resources and the Scalr agent pool, and registers the webhook endpoint with Scalr. [examples](examples) has a complete configuration for each platform.

## Upgrade

To get notified of new releases, watch this repository on GitHub and choose **Custom** > **Releases**. Scalr also shows a notice on the agent pool page when the launcher is out of date.

To upgrade a deployment:

1. Read the [changelog](CHANGELOG.md) entries between your version and the new one, and its upgrade guide in [docs](docs) when there is one, such as [UPGRADE-0.1.0.md](docs/UPGRADE-0.1.0.md).
2. Set `ref` in the module `source` to the new tag, for example `?ref=v0.2.0`.
3. Run `tofu init && tofu apply`.

Releases follow [Semantic Versioning](https://semver.org/). Before 1.0.0, a minor release can include breaking changes.

## Contributing

1. Fork the repository.
2. Create a feature branch.
3. Install [uv](https://docs.astral.sh/uv/), [just](https://just.systems/), [OpenTofu](https://opentofu.org/), [terraform-docs](https://terraform-docs.io/), and [lychee](https://lychee.cli.rs/), then run `just setup`. The command installs the Python tools and a git hook that runs the checks on each commit.
4. Run `just lint`, `just validate`, and `just test` to check your changes. CI runs the same checks. The tests use mocked providers, which need OpenTofu 1.8 or later, or Terraform 1.7 or later.
5. For a change that affects deployments, add an entry to the Unreleased section of [CHANGELOG.md](CHANGELOG.md). If users must do more than change `ref` and apply, add an upgrade guide as `docs/UPGRADE-X.Y.Z.md` and link it from the changelog entry.
6. Open a pull request. Maintainers publish releases as described in [RELEASING.md](RELEASING.md).

## License

MIT License. See [LICENSE](LICENSE).
