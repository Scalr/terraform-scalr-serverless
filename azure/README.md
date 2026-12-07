# Azure Serverless Agent Pool

Deploys a Scalr serverless agent pool on Azure. Each Terraform or OpenTofu run executes in its own Container Apps Job execution.

Product documentation: [Serverless agent pools](https://docs.scalr.io/docs/serverless-agents-pools).

## Contents

- [Architecture](#architecture)
- [Prerequisites](#prerequisites)
- [Quick start](#quick-start)
- [Configuration](#configuration)
- [Outputs](#outputs)
- [What gets created](#what-gets-created)
- [Cost estimate](#cost-estimate)
- [Troubleshooting](#troubleshooting)
- [Security](#security)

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
    accTitle: Azure serverless agent pool request flow
    accDescr: Scalr sends a webhook to API Management. API Management checks the subscription key and uses its managed identity to start a Container Apps Job execution. With the cache enabled, the single-run agent mounts the Azure Files cache. The agent connects back to Scalr to execute the run.
    scalr[Scalr] -- "webhook" --> apim[API Management<br/>authenticates webhook]
    apim -- "starts job" --> job[Container Apps Job<br/>runs Scalr agent]
    job -- "mounts, if enabled" --> files[(Azure Files cache, optional<br/>stores downloads)]
    job -. "connects back" .-> scalr
```

API Management (APIM) authenticates each webhook using the subscription key in the `Ocp-Apim-Subscription-Key` header. It uses its managed identity to start a Container Apps Job execution. The agent container runs in single-run mode (`SCALR_AGENT_SINGLE=true`). It starts in 5 to 15 seconds, connects to Scalr, executes the run, and exits. With `scalr_agent_cache_enabled = true`, the agent cache is on an Azure Files share, so later runs skip the downloads of OpenTofu and Terraform binaries, providers, and modules.

### Webhook delivery

Scalr delivers each webhook at least once and retries a failed delivery ([webhook reference](https://docs.scalr.io/docs/serverless-webhooks#response-and-retries)). The Container Apps Job start API has no idempotency key, so this module does not deduplicate deliveries. A retry can start an extra agent that finds no task and exits.

Each response reports the launcher version in the `Scalr-Launcher-Version` header and the launcher type, `azure-api-management`, in the `Scalr-Launcher-Type` header. Scalr shows both on the agent pool.

## Prerequisites

- Terraform 1.1 or later, or OpenTofu.
- The Azure CLI, signed in with `az login`, or another [azurerm authentication method](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs).
- A Scalr account, its ID, and an API token.

## Quick start

Replace `v0.1.0` with the latest tag from the [releases page](https://github.com/Scalr/terraform-scalr-serverless/releases):

```shell
git clone --branch v0.1.0 https://github.com/Scalr/terraform-scalr-serverless.git
cd terraform-scalr-serverless/azure
export SCALR_HOSTNAME=example.scalr.io SCALR_ACCOUNT_ID=acc-xxxxxxxx SCALR_TOKEN=<token>
export ARM_SUBSCRIPTION_ID=$(az account show --query id --output tsv)
tofu init && tofu apply
```

To override a variable, copy `terraform.tfvars.example` to `terraform.tfvars` and edit it. The apply creates the Azure resources and the Scalr agent pool, and registers the webhook endpoint with Scalr.

The first apply takes 10 to 15 minutes because APIM provisioning is slow. Later applies take a few minutes.

To upgrade a deployment, see [Upgrade](../README.md#upgrade).

## Configuration

| Variable | Description | Default |
|---|---|---|
| `scalr_url` | Scalr URL the agent connects to. Set it when Scalr is not at `https://<account>.scalr.io` | `https://<account>.scalr.io` |
| `azure_location` | Azure region | `eastus` |
| `resource_group_name` | Resource group name | `scalr-serverless-rg` |
| `name_prefix` | Prefix for all resource names | `scalr-agent` |
| `agent_pool_name` | Scalr agent pool name | `azure-serverless` |
| `container_image` | Agent container image | `scalr/agent:latest` |
| `container_cpu` | CPU cores per job execution | `4` |
| `container_memory_gb` | Memory (GB) per job execution. Container Apps requires 2 GB per CPU core | `8` |
| `job_timeout` | Seconds a job execution can run before Container Apps stops it | `3600` |
| `max_parallel_runs` | Maximum number of concurrent job executions | `10` |
| `agent_environment` | Extra environment variables for the agent container. See [Agent configuration](#agent-configuration) | `{}` |
| `scalr_agent_cache_enabled` | Keep the agent cache on a persistent volume shared by all runs of the pool. See the tip in [Security](#security) | `false` |
| `scalr_agent_cache_access_tier` | [Access tier](https://learn.microsoft.com/azure/storage/files/understanding-billing) of the agent cache share: `TransactionOptimized`, `Hot`, or `Cool` | `TransactionOptimized` |
| `scalr_agent_cache_quota_gb` | Size limit of the agent cache share in GiB | `50` |

### Agent configuration

Set [agent configuration options](https://docs.scalr.io/docs/configuration) with `agent_environment`. Each entry becomes an environment variable of the agent container:

```hcl
agent_environment = {
  SCALR_AGENT_NAME  = "serverless-agent"
  SCALR_AGENT_DEBUG = "true"
}
```

An entry overrides the module's value for the same name, such as `SCALR_AGENT_LOG_FORMAT`. The module always sets `SCALR_AGENT_TOKEN` and `SCALR_AGENT_SINGLE`, and rejects them in `agent_environment`.

The values are stored in plain text in the Container Apps Job. Do not put secrets in `agent_environment`.

## Outputs

| Output | Description |
|---|---|
| `webhook_url` | APIM endpoint URL. The module registers it with the Scalr agent pool |
| `api_key` | APIM subscription key (sensitive) |
| `agent_pool_id` | Scalr agent pool ID |
| `container_app_job` | Container Apps Job name |
| `resource_group_name` | Azure resource group name |

## What gets created

| Resource | Purpose |
|---|---|
| Resource group | Holds every resource of the deployment |
| Virtual network and subnet | Network for the Container Apps environment, with a network security group |
| Container Apps environment | Hosts the job |
| Container Apps Job | Runs the Scalr agent on demand |
| API Management (Consumption) | Webhook endpoint with subscription key authentication |
| Container Registry (Basic) | Mirrors the agent image from Docker Hub |
| Storage account and file share | Persistent agent cache, with `scalr_agent_cache_enabled = true` |

## Cost estimate

Most of the cost comes from these resources. The others, such as API Management and the cache storage, add little.

| Resource | Billed | Pricing |
|---|---|---|
| Container Apps Job | Per vCPU-second and GiB-second while runs execute, after a monthly free grant | [Container Apps](https://azure.microsoft.com/pricing/details/container-apps/) |
| Container Apps environment network | Azure adds a load balancer and a public IP address to the environment. Both are billed every hour, even with no runs | [Load Balancer](https://azure.microsoft.com/pricing/details/load-balancer/) |
| Container Registry (Basic) | Per day, even with no runs | [Container Registry](https://azure.microsoft.com/pricing/details/container-registry/) |

## Troubleshooting

### Check job executions

```bash
az containerapp job execution list \
  --resource-group scalr-serverless-rg \
  --name scalr-agent-agent -o table
```

### View container logs

```bash
az containerapp logs show \
  --resource-group scalr-serverless-rg \
  --name scalr-agent-agent --type system
```

### Test the webhook manually

```bash
API_KEY=$(tofu output -raw api_key)
WEBHOOK_URL=$(tofu output -raw webhook_url)
curl -s -X POST "$WEBHOOK_URL" \
  -H "Ocp-Apim-Subscription-Key: $API_KEY" \
  -H "Content-Type: application/json" -d '{}'
```

A successful request returns HTTP `200` with the job execution ID. Each request starts a new execution; the module does not deduplicate on `Idempotency-Key`.

### Stop a running execution

```bash
az rest --method POST --uri \
  "https://management.azure.com/subscriptions/{sub_id}/resourceGroups/scalr-serverless-rg/providers/Microsoft.App/jobs/scalr-agent-agent/executions/{execution_name}/stop?api-version=2024-03-01"
```

### Common issues

| Symptom | Cause | Fix |
|---|---|---|
| `MissingSubscriptionRegistration` | The `Microsoft.App` resource provider is not registered | The azurerm provider registers it (`resource_provider_registrations = "extended"`). With a restricted service principal, register it yourself: `az provider register --namespace Microsoft.App` |
| `401` on the webhook | The subscription key does not match the deployed one | Read the key again: `tofu output -raw api_key` |
| The job starts but the agent picks up no run | Wrong agent token or Scalr URL | Check the `SCALR_URL` and `SCALR_AGENT_TOKEN` environment variables of the job |
| Slow first webhook call, about 5 s | APIM Consumption cold start | Expected after an idle period |
| Extra job execution that exits without a run | Scalr retried a delivery after an execution had already started | Expected. See Webhook delivery and idempotency |

## Security

- **Webhook authentication**: every request needs the APIM subscription key in the `Ocp-Apim-Subscription-Key` header. The URL carries no secret.
- **Job start**: APIM starts executions with its system-assigned managed identity, which has the Contributor role on the job resource only.
- **Registry**: the Container Registry (Basic) uses admin credentials. The job pulls images over the Azure network.
- **Storage**: the storage account requires TLS 1.2, disables public blob access, and enables soft delete.
- **Network**: the Container Apps subnet has a network security group and is delegated to `Microsoft.App/environments`.

> [!TIP]
> All runs of the pool share the agent cache on the Azure Files share, including the OpenTofu and Terraform binaries. This suits a pool whose workspaces trust each other. For workspaces that must stay isolated, use a separate pool or keep `scalr_agent_cache_enabled = false`, the default.
