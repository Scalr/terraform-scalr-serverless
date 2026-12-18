# Scalr Serverless Agent Pool

Product documentation: [Serverless agent pools](https://docs.scalr.io/docs/serverless-agents-pools).

This repository holds Terraform and OpenTofu modules that deploy a Scalr serverless agent pool on [AWS](aws/README.md) or [Azure](azure/README.md).

The pool uses the serverless workflow: each webhook from Scalr starts a container that executes one stage of a Scalr run, such as the plan or the apply, and exits. No compute resource runs while the pool is idle, so you pay only for the compute time of the runs.

## Contents

- [Architecture](#architecture)
- [Prerequisites](#prerequisites)
- [Quick start](#quick-start)
  - [AWS](#aws)
  - [Azure](#azure)
- [Upgrade](#upgrade)
- [Uninstall](#uninstall)
- [Versioning policy](#versioning-policy)
- [Contributing](#contributing)
- [License](#license)

## Architecture

1. After the Scalr platform queues a Scalr run, it sends a webhook to the configured serverless API gateway endpoint.
2. The webhook endpoint authenticates the webhook. It runs on the cloud's serverless API platform, such as API Gateway and Lambda on AWS or API Management on Azure.
3. The serverless API platform starts a Scalr agent container on the cloud's container platform, such as an ECS Fargate task on AWS or a Container Apps Job on Azure. A run can take longer than the serverless platform's time limit, so the agent runs in a container.
4. The agent connects to Scalr, executes the run, and exits.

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
    accDescr: Scalr sends a webhook to the webhook endpoint, API Gateway and Lambda on AWS or API Management on Azure. The endpoint authenticates the webhook and starts a single-run agent container, an ECS Fargate task on AWS or a Container Apps Job execution on Azure. The agent connects back to Scalr to execute the run.
    scalr[Scalr] -- "sends webhook<br/>for a queued run" --> gateway[Webhook endpoint]
    gateway -- "authenticates webhook,<br/>starts agent container" --> agent[Container platform]
    agent -. "agent connects back,<br/>executes one run" .-> scalr
```

## Prerequisites

- Terraform or OpenTofu 1.10 or later.
- Scalr provider 3.23.0 or later, even for pools without mTLS.
- A Scalr account, its ID, and an API token, set for the Scalr provider, usually through `SCALR_HOSTNAME`, `SCALR_ACCOUNT_ID`, and `SCALR_TOKEN`.
- Credentials for the cloud provider. On Azure, also set `ARM_SUBSCRIPTION_ID`.

## Quick start

Add the module of your platform to your configuration and apply it. The apply creates the cloud resources and the Scalr agent pool, and registers the webhook endpoint with Scalr. Replace `v0.1.0` with the latest tag from the [releases page](https://github.com/Scalr/terraform-scalr-serverless/releases), and see [examples](examples) for a complete configuration of each platform.

### AWS

API Gateway and Lambda receive the webhook and start each agent as an ECS Fargate task.

Quick start example:

```hcl
terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.76"
    }
    scalr = {
      source  = "scalr/scalr"
      version = "~> 3.23"
    }
  }
}

provider "aws" {
  region = "us-east-1" # AWS region
}

module "scalr_serverless_agent_pool" {
  source = "git::https://github.com/Scalr/terraform-scalr-serverless.git//aws?ref=v0.1.0" # Pin a release tag

  agent_pool_name  = "aws-serverless" # Scalr pool name
  ecs_limit_cpu    = 4096             # CPU units per run, 1024 = 1 vCPU
  ecs_limit_memory = 8192             # Memory per run, MB

  # For production, choose an agent version, such as "x.y.z", and upgrade it after reading the
  # changelog: https://docs.scalr.io/docs/changelog. A new release can include breaking changes.
  agent_image_tag = "latest"

  agent_environment = { # Extra agent options
    # SCALR_AGENT_DEBUG = "true"
  }

  # A persistent cache lets later runs skip the binary and provider downloads.
  # Workspaces of the pool must share one security perimeter, since the cache is shared between them.
  # scalr_agent_cache_enabled = true
}
```

Set up credentials and apply:

```shell
export AWS_PROFILE=<profile>  # A profile from `aws configure` or `aws configure sso`
aws sso login                 # Only for an SSO profile
export SCALR_HOSTNAME=<account>.scalr.io SCALR_ACCOUNT_ID=<account-id> SCALR_TOKEN=<token>
tofu init && tofu apply
```

See the [AWS guide](aws/README.md) for full documentation.

### Azure

API Management receives the webhook and starts each agent as a Container Apps Job execution.

Quick start example:

```hcl
terraform {
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.0"
    }
    scalr = {
      source  = "scalr/scalr"
      version = "~> 3.23"
    }
  }
}

provider "azurerm" {
  features {}                                  # Required by azurerm
  resource_provider_registrations = "extended" # Registers Microsoft.App
}

module "scalr_serverless_agent_pool" {
  source = "git::https://github.com/Scalr/terraform-scalr-serverless.git//azure?ref=v0.1.0" # Pin a release tag

  name_prefix         = "scalr-acme"       # Globally unique name prefix
  azure_location      = "eastus"           # Azure region
  agent_pool_name     = "azure-serverless" # Scalr pool name
  container_cpu       = 4                  # CPU cores per run
  container_memory_gb = 8                  # Memory per run, GB

  # For production, choose an agent version, such as "x.y.z", and upgrade it after reading the
  # changelog: https://docs.scalr.io/docs/changelog. A new release can include breaking changes.
  agent_image_tag = "latest"

  agent_environment = { # Extra agent options
    # SCALR_AGENT_DEBUG = "true"
  }

  # A persistent cache lets later runs skip the binary and provider downloads.
  # Workspaces of the pool must share one security perimeter, since the cache is shared between them.
  # scalr_agent_cache_enabled = true
}
```

Set up credentials and apply:

```shell
az login
export ARM_SUBSCRIPTION_ID=$(az account show --query id --output tsv)
export SCALR_HOSTNAME=<account>.scalr.io SCALR_ACCOUNT_ID=<account-id> SCALR_TOKEN=<token>
tofu init && tofu apply
```

See the [Azure guide](azure/README.md) for full documentation.

## Upgrade

To get notified of new releases, watch this repository on GitHub and choose **Custom** > **Releases**. Scalr also shows a notice on the agent pool page when the serverless module version, reported by the [launcher](https://docs.scalr.io/docs/serverless-webhooks#launcher-requirements) in the `Scalr-Launcher-Version` response header, is out of date.

To upgrade a deployment:

1. Read the [changelog](CHANGELOG.md) entries between your version and the new one, and its upgrade guide in [docs](docs) when there is one, such as [UPGRADE-0.1.0.md](docs/UPGRADE-0.1.0.md).
2. Set `ref` in the module `source` to the new tag, for example `?ref=v0.2.0`.
3. Run `tofu init` to download the new module version, then review `tofu plan` and apply. If the changelog raises a provider minimum and your lock file pins an older provider, run `tofu init -upgrade` instead.

To upgrade from a release before 0.1.0, which you applied from a clone of this repository, deploy a new pool with the module next to the old one, make it the default pool, and destroy the old deployment. [UPGRADE-0.1.0.md](docs/UPGRADE-0.1.0.md#side-by-side) describes this, and also a state migration for pools that many workspaces set explicitly.

Releases follow [Semantic Versioning](https://semver.org/). Before 1.0.0, a minor release can include breaking changes.

## Uninstall

Before you destroy a deployment, unlink its agent pool in Scalr. Scalr refuses to delete a pool that is the default pool of the account or of an environment, or is set on a workspace. The module does not manage these links, so `tofu destroy` cannot remove them.

1. In Scalr, choose another default agent pool for the account and for each environment that uses this pool, and another pool for each workspace that sets it.
2. Wait until the pool has no active runs.
3. Run `tofu destroy`.

If you skip step 1, the destroy deletes the agent pool token and then fails with an error such as `Agent pool ... is linked to environments`. The error shows only when the whole destroy ends, and the pool and the resources that depend on it remain. Unlink the pool and run `tofu destroy` again.

## Versioning policy

The modules deploy the [Scalr Agent](https://docs.scalr.io/docs/agent-pools) from the [`scalr/agent`](https://hub.docker.com/r/scalr/agent) image. The agent is versioned independently from the modules.

For production, choose an agent version when you set up the pool, and pin it with `agent_image_tag`. A new agent release can include breaking changes, so read the [Scalr Agent changelog](https://docs.scalr.io/docs/changelog) before you upgrade. To upgrade the agent, change the tag to a [newer release](https://hub.docker.com/r/scalr/agent/tags) and apply.

With the default `latest`, which the quick start uses, the pool picks up new agent releases, including breaking ones, without a change on your side. On AWS, each run pulls the image. On Azure, the module imports it into the registry on the first apply of each day.

The two changelogs cover different scopes:

- [Scalr Agent changelog](https://docs.scalr.io/docs/changelog): agent changes and new Scalr platform features.
- [CHANGELOG.md](CHANGELOG.md): module changes, such as cloud resources, variables, and defaults.

## Contributing

1. Fork the repository.
2. Create a feature branch.
3. Install [uv](https://docs.astral.sh/uv/), [just](https://just.systems/), [OpenTofu](https://opentofu.org/), [terraform-docs](https://terraform-docs.io/), and [lychee](https://lychee.cli.rs/), then run `just setup`. The command installs the Python tools and a git hook that runs the checks on each commit.
4. Run `just lint`, `just validate`, and `just test` to check your changes. CI runs the same checks. The tests use mocked providers, which need OpenTofu 1.8 or later, or Terraform 1.7 or later.
5. For a change that affects deployments, add an entry to the top section of [CHANGELOG.md](CHANGELOG.md), the one marked `(Unreleased)`. If users must do more than change `ref` and apply, add an upgrade guide as `docs/UPGRADE-X.Y.Z.md` and link it from the changelog entry.
6. Open a pull request. Maintainers publish releases as described in [RELEASING.md](RELEASING.md).

## License

MIT License. See [LICENSE](LICENSE).
