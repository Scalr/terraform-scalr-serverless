# Changelog

Changes apply to both AWS and Azure unless noted. Before 1.0, minor releases can include breaking changes.

## [0.2.0](https://github.com/Scalr/terraform-scalr-serverless/tree/v0.2.0) (2026-12-22)

### Breaking

For existing pools, follow the [upgrade guide](docs/UPGRADE-0.2.0.md).

- On Azure, the deployment identity now needs permission to create a [custom role](azure/README.md#prerequisites) in the resource group. The module replaces API Management's Contributor assignment with permission to start the agent job. Webhooks can return `403` until the new assignment takes effect.
- Both modules require Scalr provider 3.23.0 or later. The Azure module also requires AzureRM 4.17.0 or later. If your lock file pins an older version, run `tofu init -upgrade` or `terraform init -upgrade`.
- Remove `SCALR_AGENT_TOKEN` and `SCALR_AGENT_SINGLE` from `agent_environment`. The modules now reject these names regardless of case.

### Added

- Pin the agent image by SHA-256 digest with `agent_image_digest` on either platform.
- Enable agent mTLS on [AWS](aws/README.md#agent-mtls) or [Azure](azure/README.md#agent-mtls) with Scalr Agent 1.17.0 or later. Set `scalr_agent_mtls_enabled = true` for module-managed certificates and choose the lifetime with `scalr_agent_mtls_certificate_validity_days`. To supply your own certificate, use `scalr_agent_tls`, `scalr_agent_tls_secrets` (AWS), or `scalr_agent_tls_key_vault` (Azure).
- On Azure, set [`log_analytics_workspace_id`](azure/README.md#agent-logs-are-missing-after-the-job-ends) to retain agent logs after a job execution ends.
- On Azure, set [`docker_hub_credentials`](azure/README.md#agent-image) to avoid anonymous pull limits when importing the agent image.

### Changed

- On AWS, the Lambda role allows only what the function uses: `ecs:RunTask` on the agent task definition, `ecs:TagResource` on the tasks that `RunTask` starts, `iam:PassRole` on the two roles of that task, and writes to its own log group. It no longer allows `ecs:StopTask` or `ecs:DescribeTasks`.
- On AWS, EFS accepts NFS only from the agent task security group.
- On Azure, the webhook returns the job start status and `{}` without forwarding Azure response headers or error details.
- Both launchers report `Scalr-Launcher-Version: 0.2.0`. The webhook API is unchanged. Launchers reporting `0.1.0` remain compatible.

### Fixed

- On Azure, plans no longer show recurring drift for `allow_tracing` on the webhook's API Management subscription.
- On AWS, Lambda returns a JSON `502` response with launcher headers when ECS omits the task ARN.
- On AWS, the module waits 90 seconds after creating or replacing EFS mount targets so the first run can resolve the cache hostname. Existing caches incur this delay once on upgrade.

[Full Changelog](https://github.com/Scalr/terraform-scalr-serverless/compare/v0.1.0...v0.2.0)

## [0.1.0](https://github.com/Scalr/terraform-scalr-serverless/tree/v0.1.0) (2026-12-15)

### Breaking

- Call the AWS or Azure module from your own configuration with Terraform or OpenTofu 1.10 or later. For deployments from a clone, follow the [upgrade guide](docs/UPGRADE-0.1.0.md) for provider settings, renamed inputs, and state migration.
- The cache is off by default. Set `scalr_agent_cache_enabled = true` during state migration to keep the existing storage. Disabling the cache deletes it.
- Use AWS provider 5.x (5.76 or later) and Python 3.11 or later for Lambda. Custom webhook callers must send `Idempotency-Key`.

### Changed

- Agents now default to 4 vCPU and 8 GB. To avoid higher compute costs, [keep the previous size](docs/UPGRADE-0.1.0.md#breaking-changes) of 2 vCPU and 4 GB.
- Agents that support `SCALR_AGENT_DEDICATED_TASK_ID` run only their assigned task.
- Agent containers and Lambda now write JSON logs. Update log queries and filters that match plain text.
- On Azure, upgrading or toggling the cache replaces the Container Apps Job. Wait for active runs to finish before applying.

### Fixed

- On AWS, Lambda no longer logs API keys, and an empty Scalr IP allowlist now blocks the plan unless `allow_all_ingress` is enabled.
- On AWS, retries of the same webhook no longer start duplicate Fargate tasks.
- On Azure, the first apply of each day refreshes the `latest` agent image.

[Full 0.1.0 changelog](https://github.com/Scalr/terraform-scalr-serverless/blob/v0.1.0/CHANGELOG.md)
