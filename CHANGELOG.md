# Changelog

This file lists the changes that affect deployments of the AWS and Azure modules. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and releases follow [Semantic Versioning](https://semver.org/). Before version 1.0, a minor release can include breaking changes.

Each entry names the platform it affects. A breaking entry says what to do before you apply the new version.

## [0.2.0](https://github.com/Scalr/terraform-scalr-serverless/tree/v0.2.0) (Unreleased)

### Breaking

- **AWS and Azure:** both modules require Scalr provider 3.23.0 or later, even when mTLS is off. Allow 3.23.0 or later in your `scalr/scalr` version constraint. If your lock file selects an older version, run `tofu init -upgrade` or `terraform init -upgrade`.
- **AWS and Azure:** `agent_environment` rejects `SCALR_AGENT_TOKEN` and `SCALR_AGENT_SINGLE` in any letter case. The agent reads lower-case names too, so they overrode the values the module sets. Remove them from `agent_environment`.

### Added

- **AWS and Azure:** set `scalr_agent_mtls_enabled = true` to have Scalr issue a client certificate, or supply your own certificate and key with `scalr_agent_tls`. Either option enables mTLS enforcement and creates a token for the mTLS host. Agent mTLS with these modules requires agent 1.17.0 or later.
- **AWS:** use [`scalr_agent_tls_secrets`](aws/README.md#agent-mtls) to enable mTLS with an existing certificate and key in Secrets Manager.
- **Azure:** use [`scalr_agent_tls_key_vault`](azure/README.md#agent-mtls) to enable mTLS with an existing certificate and key in Key Vault. The job's managed identity can read only those two secrets. The secret IDs must be versionless and belong to the `key_vault_id` vault.
- **Azure:** set [`docker_hub_credentials`](azure/README.md#agent-image) to import the agent image with a Docker Hub username and read-only access token.

### Changed

- **AWS and Azure:** Both launchers now report `Scalr-Launcher-Version: 0.2.0`. The webhook API is unchanged. Launchers reporting `0.1.0` remain compatible.

### Fixed

- **Azure:** A trailing slash in `key_vault_id` no longer produces invalid role assignment scopes for the agent's mTLS secrets.
- **AWS:** The first run could fail to resolve the EFS hostname. With the cache enabled, the module waits 90 seconds after creating or replacing mount targets. Existing caches also incur this wait once on upgrade.

[Full Changelog](https://github.com/Scalr/terraform-scalr-serverless/compare/v0.1.0...v0.2.0)

## [0.1.0](https://github.com/Scalr/terraform-scalr-serverless/tree/v0.1.0) (2026-12-15)

### Breaking

- **AWS and Azure:** `aws` and `azure` are now modules. Call them from your own configuration, for example with `source = "git::https://github.com/Scalr/terraform-scalr-serverless.git//aws?ref=<tag>"`. To move a deployment that you applied from a clone, follow the [upgrade guide](docs/UPGRADE-0.1.0.md). The agent pool, its token, and the webhook URL are kept.
- **AWS and Azure:** the modules no longer configure their providers. Set the region and other provider settings in your configuration. The AWS `aws_region` variable is removed.
- **AWS and Azure:** Terraform or OpenTofu 1.10 or later is required. Older Terraform versions fail on the agent pool's sensitive webhook header.
- **AWS and Azure:** the agent cache is off by default. All runs of the pool share the cache, so one workspace can change the binaries that other workspaces run, and the cache adds cost. To keep it, set `scalr_agent_cache_enabled = true`. Otherwise the apply deletes the EFS file system on AWS or the storage account on Azure. When you upgrade from a clone, keep the cache during the migration and turn it off in a later apply, as the [upgrade guide](docs/UPGRADE-0.1.0.md) describes.
- **AWS:** the agent cache uses the `elastic` EFS throughput mode instead of 100 MiB/s provisioned throughput. Provisioned throughput is billed even when idle. To keep it, set `scalr_agent_cache_throughput_mode = "provisioned"` and `scalr_agent_cache_provisioned_throughput = 100`.
- **Azure:** the `max_parallel_runs` variable is removed. It had no effect. Remove it from your configuration.
- **AWS and Azure:** `agent_image_registry` and `agent_image_tag` replace `ecs_image` on AWS and `container_image` on Azure. The default is still `scalr/agent:latest`. If you set the image, such as `scalr/agent:<version>`, set `agent_image_tag = "<version>"` instead, and `agent_image_registry` for another repository.
- **AWS:** the AWS provider must be 5.76 or later, below 6.0. If your lock file pins an older version, run `tofu init -upgrade`.
- **AWS:** `lambda_runtime` accepts only `python3.11` or later. Change an older value before you apply.
- **AWS:** the webhook needs an `Idempotency-Key` header, and returns the status codes from the [manual setup guide](https://docs.scalr.io/docs/serverless-aws-fargate): `202` with the `taskArn` when ECS accepts the task, `400` without the header, and `502` when the launch fails.
- **AWS and Azure:** the Lambda function and the agent containers write JSON logs. Update log queries, metric filters, and subscription filters that match the old text.

### Added

- **AWS and Azure:** the agent can run only the task it was started for. The webhook passes the `SCALR_AGENT_DEDICATED_*` options from Scalr to the agent container. With `SCALR_AGENT_DEDICATED_TASK_ID`, the agent exits when its task is already taken, canceled, or finished. Older agents ignore the option.
- **AWS and Azure:** the webhook reports the launcher type and version in the `Scalr-Launcher-Type` and `Scalr-Launcher-Version` headers. The type is `scalr-aws-lambda` or `scalr-azure-api-management`. The version is the [launcher contract version](https://docs.scalr.io/docs/serverless-webhooks#launcher-contract-versions) that the module implements, `0.1.0` in this release, not the module version. Scalr shows both on the agent pool.
- **AWS:** retries of the same webhook no longer start extra Fargate tasks. The Lambda function passes a hash of the `Idempotency-Key` header to ECS as `clientToken`.
- **AWS:** each Fargate task is tagged with its run, agent task, workspace, and environment IDs and the action, and `startedBy` is the run ID. To find the task of a run, use `aws ecs list-tasks --started-by <run-id>`. The Lambda role gets `ecs:TagResource`, limited to tagging during `RunTask`.
- **AWS and Azure:** `scalr_agent_cache_enabled` turns on the persistent agent cache. Later runs reuse the OpenTofu and Terraform binaries and the providers instead of downloading them again.
- **AWS:** `scalr_agent_cache_throughput_mode` and `scalr_agent_cache_provisioned_throughput` set the EFS throughput of the cache.
- **Azure:** `scalr_agent_cache_access_tier` and `scalr_agent_cache_quota_gb` set the access tier and size limit of the cache share. The defaults, `TransactionOptimized` and 50 GiB, are unchanged.
- **AWS and Azure:** `agent_environment` sets extra environment variables, such as `SCALR_AGENT_*` options, on the agent container.
- **AWS and Azure:** `scalr_url` sets the Scalr URL the agent connects to, for Scalr hosts other than `https://<account>.scalr.io`.
- **AWS:** `agent_pool_name` sets the name of the Scalr agent pool. The default, `webhook-agent-pool`, is the name the pool had before.
- **Azure:** the plan fails when `agent_environment` makes the webhook policy larger than API Management allows (16384 bytes).
- **AWS and Azure:** `examples/aws` and `examples/azure` contain a complete configuration for each platform.
- **Azure:** the image import signs the Azure CLI in with the service principal from the `ARM_*` variables, with a client secret or OIDC. A Scalr workspace can apply the module in a remote run with an Azure provider configuration that exports shell variables. Without a sign-in, the import fails with a message that says how to sign in.

### Changed

- **AWS and Azure:** agent containers get 4 vCPU and 8 GB by default, up from 2 vCPU and 4 GB. This doubles the compute cost per run. To keep the old size, set `ecs_limit_cpu` and `ecs_limit_memory` on AWS, or `container_cpu` and `container_memory_gb` on Azure.
- **Azure:** turning the cache on or off, and the upgrade from an earlier release, replaces the Container Apps Job. Wait for running agents to finish before you apply. For a short time after the apply, webhooks can fail with `403`, and Scalr retries them.
- **AWS:** the Lambda function starts the latest active revision of the agent task definition. A new revision no longer updates the function.
- **AWS and Azure:** the agent cache is one volume, mounted at `/scalr-agent-cache`. The apply deletes the old `providers-cache` EFS access point on AWS and file share on Azure. Wait for running agents to finish before you apply.
- **AWS and Azure:** agent containers no longer set `TF_PLUGIN_CACHE_DIR` and `TF_DATA_DIR`. The agent manages its own cache, and `TF_DATA_DIR` made all runs share one working directory.
- **AWS and Azure:** agent containers use `SCALR_AGENT_TOKEN`, `SCALR_AGENT_SINGLE`, and `SCALR_AGENT_DRIVER` instead of the old `SCALR_`-prefixed names, which agent 2.0.0 removes. `SCALR_URL` keeps its name.
- **AWS:** the default `lambda_runtime` is `python3.13`.
- **AWS:** the agent task no longer sets `SCALR_AGENT_TIMEOUT`, which had no effect. `ecs_task_stop_timeout` still sets the ECS stop timeout.

### Fixed

- **AWS:** `tofu apply` updates the Lambda function code. Before, the function kept the code of its first deployment.
- **AWS:** a webhook returns `502` when ECS cannot start the task, so Scalr retries. Before, it returned `200`.
- **AWS:** the webhook answers within Scalr's 15-second timeout. The ECS request makes one attempt with a 5-second read timeout.
- **AWS:** the Lambda function no longer logs request headers, which included the API key.
- **AWS:** a webhook with a custom `api_gateway_environment` works. Before, the stage was always `prod`, and API Gateway could not invoke the function for any other value.
- **AWS:** the plan fails when the downloaded Scalr IP allowlist is empty. Before, the API then accepted requests from any IP address. With `allow_all_ingress = true`, the check is skipped.
- **AWS:** a change to the IP allowlist or `allow_all_ingress` takes effect right away. Before, it waited for an unrelated change to redeploy the API.
- **AWS:** the EFS file system of the cache is named `<vpc_name>-cache` instead of `<vpc_name>-cache-cache`. Existing file systems are not replaced.
- **AWS:** the Name tag of the ECS tasks security group matches its name.
- **AWS:** with `allow_all_ingress = false`, plans no longer show a change to the ECS tasks security group every time.
- **Azure:** the registry no longer keeps the image of the first apply for a moving tag. With `agent_image_tag = "latest"`, the first apply of each day imports the image again. A throttled image import is retried.
- **Azure:** the image import uses the subscription of the registry. Before, it used the default subscription of the Azure CLI.
- **Azure:** an apply no longer replaces the Container Apps environment.
- **Azure:** plans no longer show a change to the workload profile of the Container Apps environment and job every time.
- **Azure:** the webhook gets an answer within Scalr's 15-second timeout: it stops waiting for the job start after 10 seconds. A start that Azure confirms late can still cause a retry and a second execution. With an agent and a Scalr version that support `SCALR_AGENT_DEDICATED_TASK_ID`, that execution finds its task taken and exits.
