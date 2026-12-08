# Changelog

This file lists the changes that affect deployments of the AWS and Azure modules. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and releases follow [Semantic Versioning](https://semver.org/). Before version 1.0, a minor release can include breaking changes.

Each entry names the platform it affects. A breaking entry says what to do before you apply the new version.

## [0.1.0](https://github.com/Scalr/terraform-scalr-serverless/tree/v0.1.0) (Unreleased)

### Breaking

- **Azure:** the `max_parallel_runs` variable is removed. It had no effect: each webhook starts its own execution. Remove it from your configuration.
- **AWS and Azure:** `aws` and `azure` are modules that you call from your own configuration, with `source = "git::https://github.com/Scalr/terraform-scalr-serverless.git//aws?ref=<tag>"` or `//azure`. They no longer configure their providers, and the AWS `aws_region` variable is removed: set the region in the `aws` provider. To move a deployment applied from a clone without redeploying it, follow the [upgrade guide](docs/UPGRADE-0.1.0.md).
- **AWS:** the `lambda_runtime` variable accepts only `python3.11` or later. If you set an older runtime, change it before you apply.
- **AWS:** the configuration requires AWS provider 5.76 or later, below 6.0. Run `tofu init -upgrade` if your lock file pins an older provider.
- **AWS and Azure:** the modules require Terraform or OpenTofu 1.10 or later. Earlier Terraform versions reject the sensitive webhook header of the agent pool. They use `moved` blocks to rename the cache resources without recreating them, the AWS module checks the cache settings with a precondition, and the Azure module imports the agent image with `terraform_data`.
- **AWS and Azure:** the agent cache is off by default. All runs of the pool share it, so a run in one workspace can change the binaries that runs in other workspaces execute, and the volume adds cost. To keep the cache, set `scalr_agent_cache_enabled = true` before you apply. Otherwise the apply deletes the EFS file system on AWS or the storage account on Azure. When you upgrade from a clone, keep the cache for the migration and turn it off in a later apply, as the [upgrade guide](docs/UPGRADE-0.1.0.md) describes.
- **AWS:** the agent cache uses the `elastic` EFS throughput mode instead of 100 MiB/s provisioned. Provisioned throughput is billed even when idle, so elastic is more cost efficient for a cache that runs read in bursts. To keep provisioned throughput, set `scalr_agent_cache_throughput_mode = "provisioned"` and `scalr_agent_cache_provisioned_throughput = 100`.
- **AWS:** the Lambda function writes JSON logs. Update CloudWatch metric filters, subscription filters, or log queries that match the old text output.
- **AWS:** the webhook returns the status codes of the [manual setup guide](https://docs.scalr.io/docs/serverless-aws-fargate): `202` with the `taskArn` when ECS accepts the launch, `400` without an `Idempotency-Key` header, and `502` when the ECS request or the launch fails. A request without the header no longer starts a task.
- **AWS and Azure:** agent containers write JSON logs (`SCALR_AGENT_LOG_FORMAT=json`). Update log queries that match the old text output.

### Added

- **Azure:** the plan fails when `agent_environment` makes the webhook policy larger than the 16384-byte limit of API Management (Consumption). The policy embeds the agent container.
- **AWS:** the `agent_pool_name` variable sets the name of the Scalr agent pool. It defaults to `webhook-agent-pool`, the name the pool had before.
- **AWS and Azure:** `examples/aws` and `examples/azure` hold a complete configuration for each platform.
- **AWS:** the Lambda function passes the SHA-256 hash of the webhook `Idempotency-Key` header to ECS `RunTask` as `clientToken`. Webhook retries for the same agent task no longer start extra Fargate tasks.
- **AWS and Azure:** the `agent_environment` variable sets extra environment variables, such as `SCALR_AGENT_*` options, on the agent container.
- **AWS and Azure:** the webhook endpoint sets the `SCALR_AGENT_DEDICATED_*` options from the `agent_environment` field of the webhook payload on the agent container. With `SCALR_AGENT_DEDICATED_TASK_ID`, the agent runs only the task it was started for and exits when that task is already taken, canceled, or finished. Agent versions without the option ignore it.
- **AWS and Azure:** the webhook response reports the launcher version in the `Scalr-Launcher-Version` header, starting with `0.1.0`, and the launcher type, the service that runs the launcher, in the `Scalr-Launcher-Type` header: `aws-lambda` on AWS and `azure-api-management` on Azure. Scalr shows both on the agent pool.
- **AWS:** the Lambda function sets `startedBy` on each Fargate task to the run ID and tags the task with the run, agent task, workspace, and environment IDs and the action. `aws ecs list-tasks --started-by <run-id>` finds the task of a run. The Lambda role gets `ecs:TagResource`, limited to tagging during `RunTask`.
- **AWS and Azure:** the `scalr_agent_cache_enabled` variable turns on the persistent agent cache. The agent keeps OpenTofu and Terraform binaries and providers there (`SCALR_AGENT_CACHE_DIR=/scalr-agent-cache`), so later runs skip the downloads. It defaults to `false`.
- **AWS:** the `scalr_agent_cache_throughput_mode` and `scalr_agent_cache_provisioned_throughput` variables set the EFS throughput of the agent cache.
- **Azure:** the `scalr_agent_cache_access_tier` and `scalr_agent_cache_quota_gb` variables set the access tier and the size limit of the agent cache share. They default to `TransactionOptimized` and 50 GiB, as before.
- **AWS and Azure:** the `scalr_url` variable sets the Scalr URL the agent connects to. It defaults to `https://<account>.scalr.io`. Set it when Scalr runs at another host.

### Changed

- **AWS:** the Lambda function starts the latest active revision of the agent task definition family. A new revision no longer updates the function, and turning the cache off no longer fails with a dependency cycle.
- **Azure:** a change of the cache setting, including the upgrade from an earlier release, replaces the Container Apps Job. Wait for running agents to finish before you apply. Until the new role assignment of API Management takes effect, webhooks can fail with `403`, and Scalr retries them.
- **AWS and Azure:** agent containers use `SCALR_AGENT_TOKEN`, `SCALR_AGENT_SINGLE`, and `SCALR_AGENT_DRIVER`. The agent deprecates the `SCALR_`-prefixed names and removes them in agent 2.0.0. `SCALR_URL` keeps its name because the agent reads only that name.
- **AWS:** the default `lambda_runtime` is `python3.13`.
- **AWS and Azure:** agent containers default to 4 vCPU and 8 GB (`ecs_limit_cpu = 4096` and `ecs_limit_memory = 8192` on AWS, `container_cpu = 4` and `container_memory_gb = 8` on Azure), up from 2 vCPU and 4 GB. This doubles the compute cost per run. Set the variables to keep the old size.
- **AWS:** the agent task no longer sets `SCALR_AGENT_TIMEOUT`. The agent has no such option, so the variable had no effect. `ecs_task_stop_timeout` still sets the ECS stop timeout.
- **AWS and Azure:** the agent cache uses one volume, mounted at `/scalr-agent-cache`. The apply deletes the `providers-cache` EFS access point on AWS and the `providers-cache` file share on Azure. Runs that started before the apply still use them through `TF_DATA_DIR`, so wait for running agents to finish before you apply.
- **AWS and Azure:** agent containers no longer set `TF_PLUGIN_CACHE_DIR` and `TF_DATA_DIR`. The agent sets its own provider cache directory for each run, and `TF_DATA_DIR` made every run share one working data directory.

### Fixed

- **AWS:** an `api_gateway_environment` other than `prod` names the stage, and the Lambda permission allows that stage. Before this fix, the stage was always `prod`, and another value left API Gateway without permission to invoke the function.
- **AWS:** the plan fails when the downloaded Scalr IP allowlist is empty and `allow_all_ingress` is `false`. Before this fix, the API accepted requests from any IP address.
- **AWS:** with `allow_all_ingress = false`, the ECS tasks security group has no ingress rule, so the plan no longer adds one on every run.
- **Azure:** plans no longer try to remove the `Consumption` workload profile that Azure adds to the Container Apps environment and job.
- **Azure:** the webhook stops waiting for the Container Apps Job start after 10 seconds, within Scalr's 15-second timeout. Before this fix, a slow start made Scalr retry and start a second execution.
- **AWS:** `tofu apply` deploys changes to the Lambda function code. Before this fix, the function kept the code from its first deployment.
- **AWS:** a webhook returns `502` when ECS cannot launch the task. Before this fix, it returned `200` and Scalr did not retry.
- **AWS:** the ECS request uses one attempt with a 5-second read timeout, so the webhook responds within Scalr's 15-second timeout.
- **AWS:** the Lambda function no longer logs the request headers, which included the API key.
- **AWS:** a change to the API Gateway IP allowlist, including `allow_all_ingress`, redeploys the API stage. Before this fix, the stage kept the old resource policy until another change redeployed it. With `allow_all_ingress = true`, the API now keeps a resource policy that allows every IP address, instead of having none.
- **AWS:** the EFS file system of the agent cache is named `<vpc_name>-cache`. Before this fix, its Name tag was `<vpc_name>-cache-cache`. An existing file system keeps its creation token, so the apply does not replace it.
- **AWS:** the Name tag of the ECS tasks security group matches its name, `ecs_security_group_name`.
- **Azure:** each new module version imports the agent image into the Container Registry again. Before this fix, the registry kept the image of the first apply, so an upgrade kept running an old agent with a moving tag such as `latest`. A throttled import is retried.
- **Azure:** an apply no longer replaces the Container Apps environment. Azure names the infrastructure resource group of an environment with a subnet, and the configuration tried to clear that name.
