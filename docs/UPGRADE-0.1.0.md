# Upgrade to 0.1.0

Before 0.1.0, you deployed the pool by applying `aws/` or `azure/` in a clone of this repository. From 0.1.0, `aws/` and `azure/` are modules that you call from your own configuration.

This guide lists the breaking changes of the release and the ways to move a clone deployment to the module. For all changes, see the [changelog](../CHANGELOG.md).

## Contents

- [Breaking changes](#breaking-changes)
- [Upgrade](#upgrade)
  - [Side by side](#side-by-side)
  - [State migration](#state-migration)
- [Rollback](#rollback)
- [AWS example](#aws-example)
- [Azure example](#azure-example)

## Breaking changes

| Change | What to do |
|---|---|
| `aws` and `azure` are modules that you call from your own configuration. The AWS `aws_region` and the Azure `max_parallel_runs` variables are removed | See [Upgrade](#upgrade), and leave `max_parallel_runs` out of the module arguments |
| The agent cache is off by default | For a state migration, keep it during the migration and turn it off in a later apply if you want: see [state migration](#state-migration) |
| AWS: the cache uses the `elastic` EFS throughput mode | To keep provisioned throughput, set `scalr_agent_cache_throughput_mode = "provisioned"` and `scalr_agent_cache_provisioned_throughput = 100` |
| Agent containers default to 4 vCPU and 8 GB, up from 2 vCPU and 4 GB | To keep the old size, set `ecs_limit_cpu` and `ecs_limit_memory` on AWS, or `container_cpu` and `container_memory_gb` on Azure |
| `agent_image_registry` and `agent_image_tag` replace `ecs_image` on AWS and `container_image` on Azure | If you set the image, such as `scalr/agent:<version>`, set `agent_image_tag = "<version>"` instead, and `agent_image_registry` for another repository |
| Terraform or OpenTofu 1.10 or later | Upgrade Terraform or OpenTofu |
| Both modules require Scalr provider 3.23.0 or later to validate the mTLS resources, even when mTLS is off | Allow 3.23.0 or later in your `scalr/scalr` version constraint. If your lock file selects an older version, run `tofu init -upgrade` or `terraform init -upgrade` |
| AWS: provider 5.76 or later, below 6.0 | Run `tofu init -upgrade` |
| AWS: `lambda_runtime` accepts only `python3.11` or later | Change an older runtime |
| The Lambda function and the agent containers write JSON logs | Update log queries and filters that match the old text |
| AWS: a webhook without an `Idempotency-Key` header returns `400` and starts no task | Send the header if you call the webhook yourself |

## Upgrade

### Side by side

We recommend this way. It needs no state changes:

1. Deploy a new pool with the module, as the [quick start](../README.md#quick-start) shows. Use a new `agent_pool_name`, and new resource names: `name_prefix` on Azure, or `vpc_name`, `api_gateway_name`, `ecs_cluster_name`, `ecs_task_name`, and `lambda_function_name` on AWS.
2. Make the new pool the default pool, and move the workspaces that set the old pool explicitly.
3. When the old pool has no active runs, run `tofu destroy` in the clone.

### State migration

Move the state of the clone deployment to the module only when many workspaces set the pool explicitly. The cloud resources and the agent pool stay in place, and the webhook URL and the API key do not change.

Run the migration with Terraform or OpenTofu 1.10 or later.

1. Create a configuration that calls the module, as in the [quick start](../README.md#quick-start) or [examples](../examples). Use the module name `scalr_serverless_agent_pool`, as the moved blocks below do.
2. Pass the values of your old `terraform.tfvars` as module arguments. Keep the names, such as `vpc_name`, `lambda_function_name`, or `name_prefix`: a different name renames or replaces resources.
3. Move the provider settings to your configuration:
   - **AWS:** set the old `aws_region` as the `region` of the `aws` provider. The module no longer has the variable.
   - **Azure:** add `features {}` and `resource_provider_registrations = "extended"` to the `azurerm` provider.
4. Keep the agent cache for the migration: set `scalr_agent_cache_enabled = true`, even if you want the cache off. The moved blocks change the address of every resource, so a delete in the same apply can run in the wrong order and fail. Turn the cache off in a later apply (step 12). On AWS, the kept cache switches from 100 MiB/s provisioned throughput to `elastic`. It also keeps the files of the old provider cache, which are harmless but take space.
5. Declare the outputs you read, such as `webhook_url` or `api_key`, as in the examples below. The module call does not keep the old root outputs. Mark `agent_token` and `api_key` as `sensitive`.
6. Add the moved blocks for your platform to your configuration, as in the examples below.
7. Run `tofu init`. With a remote backend, the commands of the next step fail before it.
8. Back up the state file, then bring the state to your configuration. With local state, copy `terraform.tfstate` from `aws/` or `azure/` of the clone. A named workspace keeps its state in `terraform.tfstate.d/<workspace>/`, so copy that file and select the same workspace in the new configuration. With a remote backend, use the same backend and workspace, or move the state with `tofu state pull` and `tofu state push`. Run `tofu state list` to check that the state holds the deployment you migrate.
9. Run `tofu plan`. On Azure with Terraform, add `-replace='module.scalr_serverless_agent_pool.module.webhook.azurerm_container_app_job.scalr_agent'` to this step and to the apply in step 11: Terraform does not replace the job on its own in this upgrade, and OpenTofu does. Each resource shows `has moved to`. Expect these other actions:
   - Updated in place: some tags and, on AWS, the Lambda function, its IAM policy, and the ECS task role policy. On Azure, the API Management policy.
   - On Azure, the Container Apps Job and its role assignment are replaced, and `terraform_data.scalr_agent_cache_mounts` is created. The replacement lets the old cache storage be deleted.
   - The API Gateway deployment and the ECS task definition get new revisions.
   - On Azure, `terraform_data.import_image` is replaced, which imports the agent image again.
   - The old `providers-cache` access point or file share is deleted.

   Stop on any create, replace, or delete that the list does not name, such as of the Scalr agent pool or its token, the API Gateway API or its key, the Lambda function, API Management, the Container Apps environment, the network, or the cache. A wrong variable value or a missing moved block usually causes it.
10. Wait for the runs in progress to finish. Their agents still use the storage that the apply deletes.
11. Run `tofu apply`. After the apply, you can remove the moved blocks. On Azure, if the apply fails while it imports the agent image, run it again; see [Azure troubleshooting](../azure/README.md#troubleshooting).
12. To turn the cache off, set `scalr_agent_cache_enabled = false`, wait for the runs in progress to finish, and run `tofu apply` again. It deletes the EFS file system or the storage account, and on Azure replaces the job again.

## Rollback

Until the apply, nothing changes in the cloud or in the state of the clone. To go back, keep using the clone. After the apply, the old configuration no longer matches the deployment, so fix the new configuration instead.

## AWS example

A clone deployment with this `terraform.tfvars`:

```hcl
aws_region       = "eu-west-1"
vpc_name         = "scalr-prod"
ecs_cluster_name = "scalr-prod-cluster"
```

becomes this configuration:

```hcl
provider "aws" {
  region = "eu-west-1" # Was aws_region
}

module "scalr_serverless_agent_pool" {
  source = "git::https://github.com/Scalr/terraform-scalr-serverless.git//aws?ref=v0.1.0"

  vpc_name         = "scalr-prod"         # Same values as in terraform.tfvars
  ecs_cluster_name = "scalr-prod-cluster"

  scalr_agent_cache_enabled = true # Keeps the existing EFS cache
}

output "webhook_url" {
  value = module.scalr_serverless_agent_pool.webhook_url
}

output "api_key" {
  value     = module.scalr_serverless_agent_pool.api_key
  sensitive = true
}

moved {
  from = module.scalr_ips
  to   = module.scalr_serverless_agent_pool.module.scalr_ips
}

moved {
  from = module.api_gateway
  to   = module.scalr_serverless_agent_pool.module.api_gateway
}

moved {
  from = module.networking
  to   = module.scalr_serverless_agent_pool.module.networking
}

moved {
  from = module.efs
  to   = module.scalr_serverless_agent_pool.module.efs
}

moved {
  from = module.lambda
  to   = module.scalr_serverless_agent_pool.module.lambda
}

moved {
  from = module.agent_pool
  to   = module.scalr_serverless_agent_pool.module.agent_pool
}

moved {
  from = module.ecs
  to   = module.scalr_serverless_agent_pool.module.ecs
}
```

## Azure example

A clone deployment with this `terraform.tfvars`:

```hcl
azure_location      = "westeurope"
resource_group_name = "scalr-prod-rg"
name_prefix         = "scalr-prod"
```

becomes this configuration:

```hcl
provider "azurerm" {
  features {}
  resource_provider_registrations = "extended"
}

module "scalr_serverless_agent_pool" {
  source = "git::https://github.com/Scalr/terraform-scalr-serverless.git//azure?ref=v0.1.0"

  azure_location      = "westeurope" # Same values as in terraform.tfvars
  resource_group_name = "scalr-prod-rg"
  name_prefix         = "scalr-prod"

  scalr_agent_cache_enabled = true # Keeps the existing Azure Files cache
}

output "webhook_url" {
  value = module.scalr_serverless_agent_pool.webhook_url
}

output "api_key" {
  value     = module.scalr_serverless_agent_pool.api_key
  sensitive = true
}

moved {
  from = module.resource_group
  to   = module.scalr_serverless_agent_pool.module.resource_group
}

moved {
  from = module.networking
  to   = module.scalr_serverless_agent_pool.module.networking
}

moved {
  from = module.storage
  to   = module.scalr_serverless_agent_pool.module.storage
}

moved {
  from = module.registry
  to   = module.scalr_serverless_agent_pool.module.registry
}

moved {
  from = module.agent_pool
  to   = module.scalr_serverless_agent_pool.module.agent_pool
}

moved {
  from = module.webhook
  to   = module.scalr_serverless_agent_pool.module.webhook
}
```
