# Upgrade from 0.1.0 to 0.2.0

Agent mTLS is optional and off by default. Enabling it requires Scalr Agent 1.17.0 or later.

1. On Azure, check that the deployment identity can [create a custom role](../azure/README.md#prerequisites) in the resource group and assign it to API Management's managed identity on the agent job.
2. Remove `SCALR_AGENT_TOKEN` and `SCALR_AGENT_SINGLE` from `agent_environment`, including any lowercase or mixed-case variants. The module sets both.
3. Change the module source from `?ref=v0.1.0` to `?ref=v0.2.0`. If you pin provider versions, use Scalr 3.23.0 or later in the 3.x series and, on Azure, AzureRM 4.17.0 or later in the 4.x series.
4. Run `tofu init` or `terraform init`. Add `-upgrade` if the lock file pins an older provider.
5. Review the plan and apply it while the pool is idle. Then start a run to verify that the agent picks it up.

On Azure, the module replaces API Management's Contributor role with a custom role that only allows starting the agent job. Webhooks can return `403` until the new role assignment takes effect.

On AWS, the upgrade adds a one-time 90-second wait if the pool uses the EFS cache.
