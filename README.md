# Scalr Serverless Agent Pool

Product documentation: [Serverless agent pools](https://docs.scalr.io/docs/serverless-agents-pools).

This repository holds Terraform and OpenTofu configurations that deploy a Scalr serverless agent pool on **AWS** or **Azure**.

Each webhook from Scalr starts a container that executes one Terraform run and exits. No container runs while the pool is idle, so you pay only for the compute time of the runs.

## Contents

- [Architecture](#architecture)
- [Platforms](#platforms)
- [Prerequisites](#prerequisites)
- [Quick start](#quick-start)
- [Upgrade](#upgrade)
- [Contributing](#contributing)
- [License](#license)

## Architecture

Solid arrows show how a webhook starts an agent and how the agent accesses its cache. The dotted arrow shows the agent's separate connection back to Scalr during the run.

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
    accDescr: Scalr sends a webhook to an API gateway. The webhook endpoint authenticates the request and starts a single-run agent container. With the cache enabled, the agent mounts a persistent provider and module cache. The agent connects back to Scalr to execute the run.
    scalr[Scalr] -- "webhook" --> gateway[Webhook endpoint<br/>authenticates request]
    gateway -- "starts" --> agent[Agent container<br/>executes one run]
    agent -- "mounts, if enabled" --> cache[(Optional persistent cache<br/>stores downloads)]
    agent -. "connects back" .-> scalr
```

1. Scalr queues a Terraform run and sends a webhook to the configured endpoint.
2. The API gateway authenticates the request with an API key.
3. The webhook endpoint starts a container with the Scalr agent in single-run mode (`SCALR_AGENT_SINGLE=true`): an ECS Fargate task on AWS, or a Container Apps Job execution on Azure. The run executes in that container, not in the endpoint.
4. The agent connects to Scalr, executes the run, and exits.
5. With `scalr_agent_cache_enabled = true`, a persistent cache keeps OpenTofu and Terraform binaries, providers, and modules between runs.

## Platforms

| | AWS | Azure |
|---|---|---|
| **Webhook gateway** | [API Gateway](https://aws.amazon.com/api-gateway/) (REST API) and [Lambda](https://aws.amazon.com/lambda/) | [API Management](https://azure.microsoft.com/en-us/products/api-management) (Consumption) |
| **Compute** | [ECS Fargate](https://aws.amazon.com/fargate/) | [Container Apps Job](https://learn.microsoft.com/en-us/azure/container-apps/jobs) |
| **Cache storage** | [EFS](https://aws.amazon.com/efs/) | [Azure Files](https://azure.microsoft.com/en-us/products/storage/files) |
| **Agent start time** | 10 to 20 s | 5 to 15 s |
| **Webhook idempotency** | Supported through the [`Idempotency-Key`](https://datatracker.ietf.org/doc/draft-ietf-httpapi-idempotency-key-header/) header. Webhook retries cannot start duplicate containers | Not supported. The Container Apps Job start API has no idempotency key, so webhook retries can start extra agents |
| **Setup and troubleshooting** | [AWS guide](aws/README.md) | [Azure guide](azure/README.md) |

## Prerequisites

- Terraform 1.2 or later, or OpenTofu.
- A Scalr account, its ID, and an API token.
- The AWS CLI or the Azure CLI, authenticated to the target account.

## Quick start

Replace `v0.1.0` with the latest tag from the [releases page](https://github.com/Scalr/terraform-scalr-serverless/releases).

AWS:

```shell
git clone --branch v0.1.0 https://github.com/Scalr/terraform-scalr-serverless.git
cd terraform-scalr-serverless/aws
export SCALR_HOSTNAME=example.scalr.io SCALR_ACCOUNT_ID=acc-xxxxxxxx SCALR_TOKEN=<token>
tofu init && tofu apply
```

Azure:

```shell
git clone --branch v0.1.0 https://github.com/Scalr/terraform-scalr-serverless.git
cd terraform-scalr-serverless/azure
export SCALR_HOSTNAME=example.scalr.io SCALR_ACCOUNT_ID=acc-xxxxxxxx SCALR_TOKEN=<token>
export ARM_SUBSCRIPTION_ID=$(az account show --query id --output tsv)
tofu init && tofu apply
```

The apply creates the cloud resources and the Scalr agent pool, and registers the webhook endpoint with Scalr. To override a variable, create `terraform.tfvars` in the platform directory.

The platform guides cover each variable, cost estimates, and troubleshooting.

## Upgrade

To get notified of new releases, watch this repository on GitHub and choose **Custom** > **Releases**. Scalr also shows a notice on the agent pool page when the launcher is out of date.

To upgrade a deployment:

1. Read the [changelog](CHANGELOG.md) entries between your version and the new one.
2. In your clone, check out the new tag, for example `git fetch --tags && git checkout v0.2.0`.
3. In the platform directory, run `tofu init && tofu apply` with the same state and `terraform.tfvars` as before.

Releases follow [Semantic Versioning](https://semver.org/). Before 1.0.0, a minor release can include breaking changes.

## Contributing

1. Fork the repository.
2. Create a feature branch.
3. Install [uv](https://docs.astral.sh/uv/), [just](https://just.systems/), [OpenTofu](https://opentofu.org/), and [lychee](https://lychee.cli.rs/), then run `just setup`. The command installs the Python tools and a git hook that runs the checks on each commit.
4. Run `just lint`, `just validate`, and `just test` to check your changes. CI runs the same checks.
5. For a change that affects deployments, add an entry to the Unreleased section of [CHANGELOG.md](CHANGELOG.md).
6. Open a pull request. Maintainers publish releases as described in [RELEASING.md](RELEASING.md).

## License

MIT License. See [LICENSE](LICENSE).
