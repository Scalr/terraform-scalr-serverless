# Azure Serverless Agent Pool

Deploys a Scalr serverless agent pool on Azure. Each Terraform or OpenTofu run executes in its own Container Apps Job execution.

Product documentation: [Serverless agent pools](https://docs.scalr.io/docs/serverless-agents-pools).

## Contents

- [Architecture](#architecture)
- [Prerequisites](#prerequisites)
- [Installation](#installation)
- [Agent configuration](#agent-configuration)
- [Agent mTLS](#agent-mtls)
- [Cache persistence](#cache-persistence)
- [Security](#security)
- [Cost estimate](#cost-estimate)
- [Troubleshooting](#troubleshooting)
- [Reference](#reference)
  - [Requirements](#requirements)
  - [Modules](#modules)
  - [Inputs](#inputs)
  - [Outputs](#outputs)

## Architecture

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
    scalr[Scalr] -- "sends webhook<br/>for a queued run" --> apim[API Management]
    apim -- "authenticates webhook,<br/>starts agent container" --> job[Container Apps Job]
    job -- "mounts, if enabled" --> files[(Optional Azure Files cache)]
    job -. "agent connects back,<br/>executes one run" .-> scalr
```

API Management (APIM) authenticates each webhook using the subscription key in the `Ocp-Apim-Subscription-Key` header. It uses its managed identity to start a Container Apps Job execution. The agent container runs in single-run mode (`SCALR_AGENT_SINGLE=true`). It starts in 5 to 15 seconds, connects to Scalr, executes the run, and exits. With the cache enabled, the agent keeps its cache on an Azure Files share. See [Cache persistence](#cache-persistence).

### Webhook delivery

Scalr delivers each webhook at least once and retries a failed delivery ([webhook reference](https://docs.scalr.io/docs/serverless-webhooks#response-and-retries)). The Container Apps Job start API has no idempotency key, so this module does not deduplicate deliveries. A retry can start an extra agent. With an agent and a Scalr version that support `SCALR_AGENT_DEDICATED_TASK_ID`, that agent finds its task taken and exits.

The webhook returns the job start status and `{}`. Each response reports the launcher version in the `Scalr-Launcher-Version` header and the launcher type, `scalr-azure-api-management`, in the `Scalr-Launcher-Type` header. Scalr shows both on the agent pool.

## Prerequisites

- Permission to create a [custom role](https://learn.microsoft.com/azure/role-based-access-control/custom-roles) in the resource group (`Microsoft.Authorization/roleDefinitions/write`) and assign it on the agent job.
- The Azure CLI. The module imports the agent image with `az acr import`. When `ARM_CLIENT_ID` and `ARM_TENANT_ID` are set with `ARM_CLIENT_SECRET` or an OIDC token (`ARM_OIDC_TOKEN` or `ARM_OIDC_TOKEN_FILE_PATH`), the import signs the CLI in with that service principal. Otherwise, sign in with `az login`.
- A POSIX shell at `/bin/sh` for the image import, such as on Linux, macOS, or WSL on Windows.
- A Scalr account, its ID, and an API token, set for the Scalr provider, usually through `SCALR_HOSTNAME`, `SCALR_ACCOUNT_ID`, and `SCALR_TOKEN`.

For the Terraform and provider versions, see [Requirements](#requirements).

## Installation

Add the module to your configuration and apply it. Replace `v0.2.0` with the latest tag from the [releases page](https://github.com/Scalr/terraform-scalr-serverless/releases):

```hcl
terraform {
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.17"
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
  source = "git::https://github.com/Scalr/terraform-scalr-serverless.git//azure?ref=v0.2.0" # Pin a release tag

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

To apply on your machine, sign in with `az login` and set `ARM_SUBSCRIPTION_ID`.

To deploy from a Scalr workspace, link the following provider configurations to it.

- An [Azure provider configuration](https://docs.scalr.io/docs/azure) with **Export provider configuration as shell variables into the run pipeline** enabled. The image import signs the Azure CLI in with these variables.
- A [Scalr provider configuration](https://docs.scalr.io/docs/scalr) with a token that has the `agent-pools:create`, `agent-pools:read`, `agent-pools:update`, and `agent-pools:delete` permissions at the account scope. The module creates an account agent pool and its token, which the workspace's own token cannot do.

> [!WARNING]
> If you deploy from a Scalr workspace, use Scalr-managed runners or a separate agent pool for installation and all future operations so the workspace can still run if the pool it manages goes offline.

The apply creates the Azure resources and the Scalr agent pool, and registers the webhook endpoint with Scalr. API Management, the registry, and the storage account need names that are unique across Azure, so choose a `name_prefix` of your own. Scalr agent pool names are unique in a Scalr account, so set a unique `agent_pool_name` for a second deployment. A complete configuration is in [examples/azure](../examples/azure/main.tf).

The first apply takes 10 to 15 minutes because APIM provisioning is slow. Later applies take a few minutes.

To upgrade a deployment, see [Upgrade](../README.md#upgrade).

## Agent configuration

Set [agent configuration options](https://docs.scalr.io/docs/configuration) with `agent_environment`. Each entry becomes an environment variable of the agent container:

```hcl
agent_environment = {
  SCALR_AGENT_DEBUG = "true"
}
```

An entry overrides the module's value for the same name, such as `SCALR_AGENT_LOG_FORMAT`. The module always sets `SCALR_AGENT_TOKEN` and `SCALR_AGENT_SINGLE`, and rejects them in `agent_environment`.

The values are stored in plain text in the Container Apps Job. Do not put secrets in `agent_environment`.

The webhook policy embeds the agent container, including these values, and API Management (Consumption) limits a policy to 16384 bytes. The plan fails when the values make the policy larger, or the apply when a value is known only then.

### Agent image

The module imports `agent_image_registry` with the `agent_image_tag` tag, by default `scalr/agent:latest` from Docker Hub, into the Container Registry, and the job runs the imported copy. Imports are anonymous by default.

To authenticate with Docker Hub, set `docker_hub_credentials = { username = "myuser", token = var.docker_hub_token }` with a [read-only access token](https://docs.docker.com/security/access-tokens/). Protect saved plans because they can contain the token. Other registries must allow anonymous pulls.

With `latest`, the first apply of each day imports the image again, so that plan shows the import replaced. Nothing runs between applies, so the job uses the image of the last apply.

For production, choose a release with `agent_image_tag = "x.y.z"` or pin the exact image with `agent_image_digest = "sha256:<64 lowercase hex digits>"`. The digest overrides the tag and disables daily imports. See the [versioning policy](../README.md#versioning-policy).

## Agent mTLS

With [agent mTLS](https://docs.scalr.io/docs/mtls), the agent pool accepts only agents that present a client certificate issued for that pool. The module turns on mTLS enforcement for the pool and passes the certificate and its private key in PEM format to the agent container as the `SCALR_AGENT_TLS_CERT` and `SCALR_AGENT_TLS_KEY` job secrets.

Agent mTLS requires the [Enterprise plan](https://docs.scalr.io/docs/mtls#requirements) and Scalr Agent 1.17.0 or later. If you set `scalr_url`, use your account's mTLS URL, such as `https://<account>.mtls.scalr.io`.

Choose one of these module inputs to enable mTLS.

| Input | Certificate | Where the private key is kept |
| --- | --- | --- |
| `scalr_agent_mtls_enabled` | The module requests and renews the certificate | The Terraform state and the job secrets |
| `scalr_agent_tls` | You issue and rotate it, and pass the PEM values | The Terraform state and the job secrets |
| `scalr_agent_tls_key_vault` | You issue and rotate it, and store it in Key Vault | Only your Key Vault secrets |

Switching between the mTLS inputs keeps enforcement on. Removing all of them turns enforcement off.

Before enabling mTLS or renewing the certificate, wait until the pool has no queued or active runs. Scalr checks only connected agents when enabling mTLS. A run waiting for approval has no connected agent, so the apply stage can stall without an error if Scalr rejects the next agent. Cancel any stalled run and start a new one.

### Certificate issued by the module

Set `scalr_agent_mtls_enabled = true` and apply the pool configuration. The module accepts 2 to 730 whole days for `scalr_agent_mtls_certificate_validity_days`. Scalr checks any stricter limits at signing.

Schedule recurring applies of the pool configuration at intervals shorter than 30% of the certificate's lifetime. A weekly schedule works for the default 90-day lifetime.

- The module renews the certificate on the first apply after **70%** of its lifetime has passed. Without a successful apply, the certificate expires and agents can no longer connect.
- At **80%**, Scalr shows a warning on the pool's **Certificates** tab if an agent used the certificate in the last 30 days.

Changing the lifetime also triggers renewal. Each renewal generates a new private key and revokes the old certificate.

#### Force certificate renewal

Revocation alone does not trigger renewal. To replace a revoked certificate and its key, run this command from the directory that contains the pool configuration.

```shell
tofu apply -replace='module.agent_pool.time_rotating.agent_certificate[0]'
```

When your configuration calls the module, prefix the resource addresses in this section with `module.<name>.`, such as `module.scalr_serverless_agent_pool.module.agent_pool.time_rotating.agent_certificate[0]`.

### Certificate issued manually

The module creates the agent pool, so issue the certificate for that pool after the first apply:

1. Apply the module without the mTLS inputs.
2. Create a private key and a CSR as described in [Generate a keypair and CSR](https://docs.scalr.io/docs/mtls#2-generate-a-keypair-and-csr).
3. Sign the CSR with the API. Do not turn on mTLS for the pool in Scalr, because the module turns it on in the next apply. Until then, the pool has no **Certificates** tab to upload the CSR. Take `<agent-pool-id>` from the `agent_pool_id` output:

   ```shell
   jq -n --rawfile csr ~/.scalr-agent/ssl/scalr-agent.csr '{csr: $csr}' |
     curl -sSf -X POST "https://<account>.scalr.io/api/iacp/v3/agent-pools/<agent-pool-id>/actions/sign-csr" \
       -H "Authorization: Bearer $SCALR_TOKEN" -H "Content-Type: application/json" -d @- |
     jq -r .certificate > ~/.scalr-agent/ssl/scalr-agent.crt
   ```

4. Set the certificate and the key in one of two ways and apply again:

   - **Values.** The module stores them as job secrets. Terraform also keeps them in the state:

     ```hcl
     scalr_agent_tls = {
       cert = file("~/.scalr-agent/ssl/scalr-agent.crt")
       key  = file("~/.scalr-agent/ssl/scalr-agent.key")
     }
     ```

   - **Key Vault secrets.** To keep the private key out of Terraform state, store the certificate and key as separate secrets in a vault that uses Azure RBAC. Provide the vault resource ID and both versionless secret IDs.

     Writing secrets requires a data role such as **Key Vault Secrets Officer**, even for a subscription **Owner**. The identity deploying the module needs permission to assign **Key Vault Secrets User** to the job's managed identity on both secrets.

     ```hcl
     scalr_agent_tls_key_vault = {
       cert_secret_id = "https://scalr-agent-kv.vault.azure.net/secrets/agent-cert"
       key_secret_id  = "https://scalr-agent-kv.vault.azure.net/secrets/agent-key"
       key_vault_id   = azurerm_key_vault.agent.id
     }
     ```

With mTLS, `agent_environment` cannot set the `SCALR_AGENT_TLS_*` options.

Nothing renews a certificate that you issue manually. Note when it expires, which the **Certificates** tab of the pool shows. Scalr warns on that tab once 80% of the lifetime of a recently used certificate has passed. See [Rotation and revocation](https://docs.scalr.io/docs/mtls#rotation-and-revocation). To rotate the certificate, repeat steps 2 and 3 for the same pool before it expires, and replace the old values:

- **`scalr_agent_tls_key_vault`:** update both Key Vault secrets. Container Apps refreshes versionless references within 30 minutes, and later executions use the new values. A job execution that starts between the two updates gets a mismatched pair and fails to start, so update them when no runs are starting.
- **`scalr_agent_tls`:** change the values and apply the module again.

Verify that a new run uses the new certificate. Wait for all runs started with the old certificate to finish, then revoke it on the **Certificates** tab.

### Recover from a failed apply

- **Scalr cannot sign the certificate or enable mTLS.** Agents continue to connect without mTLS. The error `Non-mTLS agents were found in this agent pool` lists agents without certificates. If the list includes the agent deploying the module, move its workspace to another agent pool and retry.
- **The apply fails after enforcement is on.** Agents cannot connect until an apply completes. Fix the cause and apply again, or remove the mTLS inputs and apply to turn enforcement off.
- **Enforcement is already on for the pool**, for example turned on in Scalr. The apply fails. Import the enforcement, then apply again:

  ```shell
  tofu import 'module.agent_pool.scalr_agent_pool_mtls_enforcement.webhook[0]' <agent-pool-id>
  ```

## Cache persistence

Each run starts in a fresh container, so by default the agent downloads OpenTofu or Terraform and the providers on every run. A persistent cache keeps them between runs.

With `scalr_agent_cache_enabled = true`, the module adds an Azure Files share and mounts it at `/scalr-agent-cache` in every agent container (`SCALR_AGENT_CACHE_DIR`). The agent keeps the software binaries and the [provider cache](https://docs.scalr.io/docs/providers-cache) there. To cache modules as well, turn on the [module cache](https://docs.scalr.io/docs/modules-cache):

```hcl
scalr_agent_cache_enabled = true

agent_environment = {
  SCALR_AGENT_MODULE_CACHE_ENABLED = "true"
}
```

Benefits:

- Faster runs: later runs skip the downloads.
- Less network traffic, and runs keep working with cached versions during a registry outage.

Drawbacks:

- All runs of the pool share the cache, including the binaries that later runs execute. A run in one workspace can change what runs in other workspaces execute. Enable the cache only for a pool whose workspaces share one security perimeter, and use a separate pool for workspaces that must stay isolated.
- The share adds cost. See [Cost estimate](#cost-estimate).
- All runs share the throughput of the share, so many concurrent runs can slow each other down.

Turning the cache on or off replaces the Container Apps Job, which stops its running executions. Apply when no runs are in progress. Until the new role assignment takes effect, webhooks can fail with `403`, and Scalr retries them.

The `scalr_agent_cache_access_tier` and `scalr_agent_cache_quota_gb` variables set the share's [access tier](https://learn.microsoft.com/azure/storage/files/understanding-billing) and size limit. When the cache reaches the limit, runs fail to write to it.

## Security

- **Webhook**: API Management accepts a request only with the subscription key. It does not check the source IP address.
- **API Management identity**: the module grants only `Microsoft.App/jobs/start/action` on the agent job. Azure lets a caller with this permission [override the image for an execution and use job secrets](https://learn.microsoft.com/azure/container-apps/jobs#permissions). Restrict who can edit the webhook policy.
- **Agent token**: stored as a secret of the Container Apps Job. Values in `agent_environment` are plain text in the job, so do not put secrets there.
- **Registry**: the Container Registry uses admin credentials and allows public network access.
- **Runs** share the agent container. With Scalr Agent 1.17.0 or later, runs do not inherit the pool token or private key as environment variables. On older versions, runs may still read the pool token from the agent's environment. With `scalr_agent_tls_key_vault`, runs can still read the key from Key Vault using the job's identity. Use separate pools and certificates for workloads that must not share credentials.
- **Cache**: when enabled, all runs of the pool share it. See [Cache persistence](#cache-persistence).

## Cost estimate

Most of the cost comes from these resources. The others, such as API Management and the cache storage, add little.

| Resource | Billed | Pricing |
|---|---|---|
| Container Apps Job | Per vCPU-second and GiB-second while runs execute, after a monthly free grant | [Container Apps](https://azure.microsoft.com/pricing/details/container-apps/) |
| Container Apps environment network | Azure adds a load balancer and a public IP address to the environment. Both are billed every hour, even with no runs | [Load Balancer](https://azure.microsoft.com/pricing/details/load-balancer/) |
| Container Registry (Basic) | Per day, even with no runs | [Container Registry](https://azure.microsoft.com/pricing/details/container-registry/) |

With no runs, the registry and the load balancer and public IP address that Azure adds to the environment still cost tens of dollars a month.

## Troubleshooting

This section lists common issues and how to fix them.

If your problem is not listed, or you are not sure what went wrong, [open an issue](https://github.com/Scalr/terraform-scalr-serverless/issues). Questions are welcome too. Include the module version, the error, and the webhook response from the delivery in Scalr, and remove secrets such as the API key.

Some entries run `tofu output`. These commands need the module outputs in your configuration:

```hcl
output "webhook_url" {
  value = module.scalr_serverless_agent_pool.webhook_url
}

output "api_key" {
  value     = module.scalr_serverless_agent_pool.api_key
  sensitive = true
}
```

The other commands use the default resource names. Replace them if you set `resource_group_name` or `name_prefix`.

### Agent logs are missing after the job ends

By default, you can read agent logs only while the job runs. To retain logs for future runs, set `log_analytics_workspace_id` to the resource ID of a Log Analytics workspace and apply the pool configuration.

### Apply fails while importing the agent image

If Docker Hub returns `TOOMANYREQUESTS`, [authenticate the import](#agent-image) or wait for the pull limit to reset, then run `tofu apply` again.

With `Azure CLI is not signed in`, the import found no sign-in. On your machine, run `az login`. In a Scalr workspace, link an [Azure provider configuration](https://docs.scalr.io/docs/azure) that uses a client secret or OIDC, and enable **Export provider configuration as shell variables into the run pipeline** on it.

### Apply fails with `MissingSubscriptionRegistration`

The `Microsoft.App` resource provider is not registered in the subscription. The azurerm provider registers it with `resource_provider_registrations = "extended"`, as in the installation example, but a restricted service principal cannot. Register it yourself:

```shell
az provider register --namespace Microsoft.App
```

### Webhook fails with `401`

The subscription key does not match the deployed one. If you call the webhook yourself, read the key with `tofu output -raw api_key`. To test the webhook:

```shell
curl -s -X POST "$(tofu output -raw webhook_url)" \
  -H "Ocp-Apim-Subscription-Key: $(tofu output -raw api_key)" \
  -H "Content-Type: application/json" -d '{}'
```

A successful request returns the `2xx` status of the job start and an empty JSON object, `{}`. Each request starts a new execution.

### Job starts but the agent picks up no run

Check the agent log for an invalid pool token, an incorrect Scalr URL, or a connection failure.

Check that `SCALR_AGENT_TOKEN` references the `scalr-token` job secret. Without mTLS, check that `SCALR_URL` points to your Scalr account.

With mTLS, see [Agent cannot connect to a pool with mTLS](#agent-cannot-connect-to-a-pool-with-mtls).

### Extra execution exits without a run

Scalr retried a delivery after an execution had already started. The Container Apps Job start API has no idempotency key, so the module cannot deduplicate retries. This is expected. With an agent and a Scalr version that support `SCALR_AGENT_DEDICATED_TASK_ID`, the extra agent finds its task taken and exits. Without it, the extra agent can take another queued task of the pool. See [Webhook delivery](#webhook-delivery).

### Execution keeps running after its run ended

Stop it by name:

```shell
az containerapp job stop \
  --resource-group scalr-serverless-rg --name scalr-agent-agent \
  --job-execution-name <execution-name>
```

`job_timeout` stops any execution after that many seconds.

### Agent cannot connect to a pool with mTLS

If Scalr rejects the agent, the run can stall in **Planning** or **Applying** without an error. Look up the agent log message in [mTLS troubleshooting](https://docs.scalr.io/docs/mtls#troubleshooting). Cancel the stalled run, fix the cause, then start a new run.

For a revoked certificate issued by the module, [force certificate renewal](#force-certificate-renewal).

### First webhook call takes about 5 seconds

API Management (Consumption) starts cold after an idle period. This is expected.

### First run is slow with the cache enabled

The agent downloads OpenTofu or Terraform and the providers into the empty Azure Files share. Later runs use the cache. See [Cache persistence](#cache-persistence).

## Reference

<!-- BEGIN_TF_DOCS -->
### Requirements

| Name | Version |
| ---- | ------- |
| terraform | >= 1.10 |
| azurerm | ~> 4.17 |
| scalr | ~> 3.23 |

### Modules

| Name | Source | Version |
| ---- | ------ | ------- |
| resource_group | ./modules/resource-group | n/a |
| networking | ./modules/networking | n/a |
| storage | ./modules/storage | n/a |
| registry | ./modules/registry | n/a |
| agent_pool | ../modules/scalr/agent-pool | n/a |
| webhook | ./modules/webhook | n/a |

### Inputs

| Name | Description | Default |
| ---- | ----------- | ------- |
| azure_location | Azure region | `"eastus"` |
| resource_group_name | Resource group name | `"scalr-serverless-rg"` |
| name_prefix | Prefix for all resource names. API Management, the registry, and the storage account need names that are unique across Azure | `"scalr-agent"` |
| agent_pool_name | Scalr agent pool name | `"azure-serverless"` |
| agent_image_registry | Agent image repository, such as `scalr/agent`. Prefix it with the registry host for a registry other than Docker Hub, such as `ghcr.io/acme/agent`. Set `agent_image_tag` or `agent_image_digest` separately. Set `docker_hub_credentials` to authenticate with Docker Hub | `"scalr/agent"` |
| agent_image_tag | Agent image tag, such as `x.y.z`. With `latest`, the first apply of each day imports the image again. See the versioning policy in the README | `"latest"` |
| agent_image_digest | Agent image digest (`sha256:` and 64 lowercase hex digits). Overrides `agent_image_tag` | `null` |
| docker_hub_credentials | Docker Hub username and read-only access token for the [agent image](#agent-image) import. Other registries always use anonymous pulls | `null` |
| container_cpu | CPU cores per job execution | `4` |
| container_memory_gb | Memory (GB) per job execution. Container Apps requires 2 GB per CPU core | `8` |
| job_timeout | Seconds a job execution can run before Container Apps stops it | `3600` |
| log_analytics_workspace_id | To keep a history of agent logs, specify the resource ID of a Log Analytics workspace. By default, the module does not retain logs for completed jobs | `null` |
| agent_environment | Extra environment variables for the agent container, such as [agent options](https://docs.scalr.io/docs/configuration). The values are stored in plain text. See [Agent configuration](#agent-configuration) | `{}` |
| scalr_url | Scalr URL for the agent. Without mTLS, the default is `https://<account>.scalr.io`. With mTLS, leave this unset or specify your account's mTLS URL | `null` |
| scalr_agent_cache_enabled | Keep the agent cache on a persistent volume shared by all runs of the pool. See [Cache persistence](#cache-persistence) | `false` |
| scalr_agent_cache_access_tier | [Access tier](https://learn.microsoft.com/azure/storage/files/understanding-billing) of the agent cache share: `TransactionOptimized`, `Hot`, or `Cool` | `"TransactionOptimized"` |
| scalr_agent_cache_quota_gb | Size limit of the agent cache share in GiB | `50` |
| scalr_agent_tls | PEM client certificate and private key for [agent mTLS](#agent-mtls). The module stores them as job secrets. They are also kept in the Terraform state | `null` |
| scalr_agent_tls_key_vault | Versionless IDs of existing Key Vault secrets with the PEM client certificate and private key for [agent mTLS](#agent-mtls), and the resource ID of their vault. The vault must use Azure RBAC. Agents started after a secret changes use the new value | `null` |
| scalr_agent_mtls_enabled | Require an mTLS client certificate from the agents of the pool, and issue one for them in the same apply. See [Agent mTLS](#agent-mtls) | `false` |
| scalr_agent_mtls_certificate_validity_days | Validity period in whole days (2 to 730) for certificates issued when `scalr_agent_mtls_enabled` is true. Changing this value replaces the certificate and key | `90` |

### Outputs

| Name | Description |
| ---- | ----------- |
| agent_pool_id | Scalr agent pool ID |
| agent_token | Scalr agent token |
| webhook_url | API Management endpoint URL. The module registers it with the Scalr agent pool |
| api_key | API Management subscription key for webhook authentication |
| container_app_environment | Container Apps environment name |
| container_app_job | Container Apps Job name |
| resource_group_name | Azure resource group name |
<!-- END_TF_DOCS -->
