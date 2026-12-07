# Upgrade to 0.1.0

Before 0.1.0, you deployed the pool by applying `aws/` or `azure/` in a clone of this repository. From 0.1.0, `aws/` and `azure/` are modules that you call from your own configuration. The cloud resources and the Scalr agent pool stay in place: you move their state, and nothing is redeployed. The webhook URL and the API key do not change.

For all changes in this release, see the [changelog](../CHANGELOG.md).

## Contents

- [Steps](#steps)
- [AWS example](#aws-example)
- [Azure example](#azure-example)

## Steps

1. Create a configuration that calls the module, as in the [quick start](../README.md#quick-start) or [examples](../examples). Use the module name `scalr_serverless`, as the moved blocks below do.
2. Pass the values of your old `terraform.tfvars` as module arguments. Names such as `vpc_name`, `ecs_cluster_name`, `lambda_function_name`, or `name_prefix` must match, or the plan replaces resources.
3. Move the provider settings to your configuration:
   - **AWS:** set the old `aws_region` as the `region` of the `aws` provider. The module no longer has the variable.
   - **Azure:** add `features {}` and `resource_provider_registrations = "extended"` to the `azurerm` provider.
4. Decide on the agent cache. It is now off by default, so the apply deletes the EFS file system or the storage account. To keep it, set `scalr_agent_cache_enabled = true`. On AWS, the cache then switches from 100 MiB/s provisioned throughput to `elastic`.
5. Bring the state to your configuration. With local state, copy `terraform.tfstate` from `aws/` or `azure/` of the clone. With a remote backend, use the same backend or move the state with `tofu state pull` and `tofu state push`.
6. Add the moved blocks for your platform to your configuration, as in the examples below.
7. Run `tofu init && tofu plan`. Each resource shows `has moved to`. The plan creates and replaces nothing. It updates some tags in place, deletes the cache unless you kept it, and on Azure imports the agent image again.
8. Run `tofu apply`. After the apply, you can remove the moved blocks.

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

module "scalr_serverless" {
  source = "git::https://github.com/Scalr/terraform-scalr-serverless.git//aws?ref=v0.1.0"

  vpc_name         = "scalr-prod"         # Same values as in terraform.tfvars
  ecs_cluster_name = "scalr-prod-cluster"

  scalr_agent_cache_enabled = true # Keeps the existing EFS cache
}

moved {
  from = module.scalr_ips
  to   = module.scalr_serverless.module.scalr_ips
}

moved {
  from = module.api_gateway
  to   = module.scalr_serverless.module.api_gateway
}

moved {
  from = module.networking
  to   = module.scalr_serverless.module.networking
}

moved {
  from = module.efs
  to   = module.scalr_serverless.module.efs
}

moved {
  from = module.lambda
  to   = module.scalr_serverless.module.lambda
}

moved {
  from = module.agent_pool
  to   = module.scalr_serverless.module.agent_pool
}

moved {
  from = module.ecs
  to   = module.scalr_serverless.module.ecs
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

module "scalr_serverless" {
  source = "git::https://github.com/Scalr/terraform-scalr-serverless.git//azure?ref=v0.1.0"

  azure_location      = "westeurope" # Same values as in terraform.tfvars
  resource_group_name = "scalr-prod-rg"
  name_prefix         = "scalr-prod"

  scalr_agent_cache_enabled = true # Keeps the existing Azure Files cache
}

moved {
  from = module.resource_group
  to   = module.scalr_serverless.module.resource_group
}

moved {
  from = module.networking
  to   = module.scalr_serverless.module.networking
}

moved {
  from = module.storage
  to   = module.scalr_serverless.module.storage
}

moved {
  from = module.registry
  to   = module.scalr_serverless.module.registry
}

moved {
  from = module.agent_pool
  to   = module.scalr_serverless.module.agent_pool
}

moved {
  from = module.webhook
  to   = module.scalr_serverless.module.webhook
}
```
