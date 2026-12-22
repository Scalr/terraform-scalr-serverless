# AWS Serverless Agent Pool

Deploys a Scalr serverless agent pool on AWS. Each Terraform or OpenTofu run executes in its own ECS Fargate task.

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
  - [Providers](#providers)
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
    accTitle: AWS serverless agent pool request flow
    accDescr: Scalr sends a webhook to API Gateway. API Gateway checks the API key and, by default, the source IP, then invokes Lambda. Lambda calls ECS RunTask to start a single-run Fargate task. With the cache enabled, the agent mounts the EFS cache. The agent connects back to Scalr to execute the run.
    scalr[Scalr] -- "sends webhook<br/>for a queued run" --> apigw[API Gateway]
    apigw -- "authenticates webhook" --> lambda[Lambda]
    lambda -- "starts agent container" --> ecs[ECS Fargate]
    ecs -- "mounts, if enabled" --> efs[(Optional EFS cache)]
    ecs -. "agent connects back,<br/>executes one run" .-> scalr
```

API Gateway authenticates each webhook using the API key in the `x-api-key` header and, by default, checks that the source IP is on the Scalr allowlist. It then invokes Lambda, which calls ECS `RunTask` to start a Fargate task with the Scalr agent in single-run mode (`SCALR_AGENT_SINGLE=true`). The task starts in 10 to 20 seconds. The run executes in the Fargate task, so the 15-minute Lambda limit does not apply to it. The agent connects to Scalr, executes the run, and exits. With the cache enabled, the agent keeps its cache on EFS. See [Cache persistence](#cache-persistence).

### Webhook delivery

Scalr delivers each webhook at least once, with the agent task ID in the `Idempotency-Key` header, or `<agent-task-id>-<attempt>` for a requeued task, and retries a failed delivery ([webhook reference](https://docs.scalr.io/docs/serverless-webhooks#response-and-retries)). The Lambda function passes a hash of that key to ECS `RunTask` as `clientToken`, so a retry starts no second Fargate task. ECS keeps the token for 24 hours or until one hour after the task stops, whichever comes first ([ECS idempotency](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/ECS_Idempotency.html)). A retry after that starts another task. With an agent and a Scalr version that support `SCALR_AGENT_DEDICATED_TASK_ID`, that task finds its run taken and exits. It returns `202` with the `taskArn`, `400` without the header, and `502` when ECS cannot launch the task.

Each response reports the function version in the `Scalr-Launcher-Version` header and the launcher type, `scalr-aws-lambda`, in the `Scalr-Launcher-Type` header. Scalr shows both on the agent pool.

### Task tags

The function sets `startedBy` on each Fargate task to the run ID. To find the task of a run:

```shell
aws ecs list-tasks --cluster <cluster> --started-by <run-id>
```

The function also tags the task with values from the webhook payload:

| Tag | Value |
|---|---|
| `scalr.io/run-id` | Run ID |
| `scalr.io/agent.task-id` | Agent task ID |
| `scalr.io/workspace-id` | Workspace ID |
| `scalr.io/environment-id` | Environment ID |
| `scalr.io/action` | Task type, such as `plan` or `apply` |

To split Fargate costs by workspace in Cost Explorer, activate the tags as cost allocation tags.

## Prerequisites

- The AWS CLI, authenticated to an account where you can create VPC, API Gateway, Lambda, ECS, EFS, IAM, and Secrets Manager resources.
- A Scalr account, its ID, and an API token, set for the Scalr provider, usually through `SCALR_HOSTNAME`, `SCALR_ACCOUNT_ID`, and `SCALR_TOKEN`.

For the Terraform and provider versions, see [Requirements](#requirements).

## Installation

Add the module to your configuration and apply it. Replace `v0.2.0` with the latest tag from the [releases page](https://github.com/Scalr/terraform-scalr-serverless/releases):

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
  source = "git::https://github.com/Scalr/terraform-scalr-serverless.git//aws?ref=v0.2.0" # Pin a release tag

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

To apply on your machine, sign in with the AWS CLI, for example with `aws sso login`, and set `AWS_PROFILE`.

To deploy from a Scalr workspace, link the following provider configurations to it.

- An [AWS provider configuration](https://docs.scalr.io/docs/aws).
- A [Scalr provider configuration](https://docs.scalr.io/docs/scalr) with a token that has the `agent-pools:create`, `agent-pools:read`, `agent-pools:update`, and `agent-pools:delete` permissions at the account scope. The module creates an account agent pool and its token, which the workspace's own token cannot do.

> [!WARNING]
> If you deploy from a Scalr workspace, use Scalr-managed runners or a separate agent pool for installation and all future operations so the workspace can still run if the pool it manages goes offline.

The apply creates the AWS resources and the Scalr agent pool, and registers the webhook endpoint with Scalr. The provider's `region` selects the AWS region. For a second deployment in the same AWS account, set unique `ecs_cluster_name`, `ecs_task_name`, `lambda_function_name`, and `vpc_name`. Scalr agent pool names are unique in a Scalr account, so also set a unique `agent_pool_name`. A complete configuration is in [examples/aws](../examples/aws/main.tf).

To upgrade a deployment, see [Upgrade](../README.md#upgrade).

## Agent configuration

Set [agent configuration options](https://docs.scalr.io/docs/configuration) with `agent_environment`. Each entry becomes an environment variable of the agent container:

```hcl
agent_environment = {
  SCALR_AGENT_DEBUG = "true"
}
```

An entry overrides the module's value for the same name, such as `SCALR_AGENT_LOG_FORMAT`. The module always sets `SCALR_AGENT_TOKEN` and `SCALR_AGENT_SINGLE`, and rejects them in `agent_environment`.

The values are stored in plain text in the ECS task definition. Do not put secrets in `agent_environment`.

### Agent image

The agent runs `agent_image_registry` with the `agent_image_tag` tag, by default `scalr/agent:latest` from Docker Hub. Fargate pulls the image when each task starts, so with `latest`, each run gets the newest agent.

For production, choose a release with `agent_image_tag = "x.y.z"` or pin the exact image with `agent_image_digest = "sha256:<64 lowercase hex digits>"`. The digest overrides the tag. See the [versioning policy](../README.md#versioning-policy).

## Agent mTLS

With [agent mTLS](https://docs.scalr.io/docs/mtls), the agent pool accepts only agents that present a client certificate issued for that pool. The module turns on mTLS enforcement for the pool and passes the certificate and its private key in PEM format to the agent container as the `SCALR_AGENT_TLS_CERT` and `SCALR_AGENT_TLS_KEY` secrets.

Agent mTLS requires the [Enterprise plan](https://docs.scalr.io/docs/mtls#requirements) and Scalr Agent 1.17.0 or later. If you set `scalr_url`, use your account's mTLS URL, such as `https://<account>.mtls.scalr.io`.

Choose one of these module inputs to enable mTLS.

| Input | Certificate | Where the private key is kept |
| --- | --- | --- |
| `scalr_agent_mtls_enabled` | The module requests and renews the certificate | The Terraform state and Secrets Manager |
| `scalr_agent_tls` | You issue and rotate it, and pass the PEM values | The Terraform state and Secrets Manager |
| `scalr_agent_tls_secrets` | You issue and rotate it, and store it in Secrets Manager | Only your Secrets Manager secrets |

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

   - **Values.** The module stores them in Secrets Manager. Terraform also keeps them in the state:

     ```hcl
     scalr_agent_tls = {
       cert = file("~/.scalr-agent/ssl/scalr-agent.crt")
       key  = file("~/.scalr-agent/ssl/scalr-agent.key")
     }
     ```

   - **Existing secrets.** Store each value as a plain-text secret and pass the complete ARNs. Add `kms_key_arn` if a customer-managed KMS key encrypts them. The key stays out of the Terraform state:

     ```hcl
     scalr_agent_tls_secrets = {
       cert_secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:scalr-agent-cert-AbCdEf"
       key_secret_arn  = "arn:aws:secretsmanager:us-east-1:123456789012:secret:scalr-agent-key-AbCdEf"
     }
     ```

The Task Execution Role can read only the agent token and these two secrets. With mTLS, `agent_environment` cannot set the `SCALR_AGENT_TLS_*` options.

Nothing renews a certificate that you issue manually. Note when it expires, which the **Certificates** tab of the pool shows. Scalr warns on that tab once 80% of the lifetime of a recently used certificate has passed. See [Rotation and revocation](https://docs.scalr.io/docs/mtls#rotation-and-revocation). To rotate the certificate, repeat steps 2 and 3 for the same pool before it expires, and replace the old values:

- **`scalr_agent_tls_secrets`:** update both secrets. Agents started afterwards use the new values. A task that starts between the two updates gets a mismatched pair and fails to start, so update them when no runs are starting.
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

With `scalr_agent_cache_enabled = true`, the module adds an EFS file system and mounts it at `/scalr-agent-cache` in every agent container (`SCALR_AGENT_CACHE_DIR`). The agent keeps the software binaries and the [provider cache](https://docs.scalr.io/docs/providers-cache) there. To cache modules as well, turn on the [module cache](https://docs.scalr.io/docs/modules-cache):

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
- The file system adds cost. See [Cost estimate](#cost-estimate).
- After creating EFS mount targets, the module waits 90 seconds for DNS propagation, as [AWS recommends](https://docs.aws.amazon.com/efs/latest/ug/mounting-fs-mount-cmd-dns-name.html).
- All runs share the throughput of the file system, so many concurrent runs can slow each other down.

The `scalr_agent_cache_throughput_mode` variable sets the EFS [throughput mode](https://docs.aws.amazon.com/efs/latest/ug/performance.html#throughput-modes). The default `elastic` mode scales with the runs and bills for the data they read and write. The `provisioned` mode bills for a fixed throughput every hour, even with no runs.

## Security

- **Webhook**: API Gateway accepts a request only with the API key and from a [Scalr IP address](https://scalr.io/.well-known/allowlist.txt). `allow_all_ingress = true` drops the IP check and also allows inbound traffic to the agent tasks, so use it only for testing.
- **Agent token**: stored in Secrets Manager. Values in `agent_environment` are plain text in the task definition, so do not put secrets there.
- **Lambda role**: the function can start only the agent task definition, tag only the tasks it starts, pass only the two roles of that task to ECS, and write only to its own log group.
- **Network**: agent tasks run in public subnets with a public IP address and unrestricted outbound traffic.
- **Runs** share the agent container. With Scalr Agent 1.17.0 or later, runs do not inherit the pool token or private key as environment variables. On older versions, runs may still read the pool token from the agent's environment. Use separate pools and certificates for workloads that must not share credentials.
- **Cache**: when enabled, all runs of the pool share it. EFS accepts NFS only from the agent task security group. See [Cache persistence](#cache-persistence).

## Cost estimate

Most of the cost comes from these resources. The others, such as API Gateway, Lambda, and Secrets Manager, add little.

| Resource | Billed | Pricing |
|---|---|---|
| ECS Fargate | Per vCPU and GB of memory, by the second, while runs execute | [Fargate](https://aws.amazon.com/fargate/pricing/) |
| EFS, with `scalr_agent_cache_enabled = true` | Per GB stored, and per GB read and written in the default `elastic` mode. The `provisioned` mode bills every hour instead, even with no runs | [EFS](https://aws.amazon.com/efs/pricing/) |

With no runs, the deployment costs under a dollar a month. An enabled cache adds the EFS charges of the table above.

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

The other commands use the default resource names. Replace them if you set `ecs_cluster_name` or `lambda_function_name`.

### Webhook fails with `403`

API Gateway rejects a request with a wrong API key or from an IP address outside the Scalr allowlist.

- If you call the webhook yourself, read the deployed key with `tofu output -raw api_key`.
- Compare the source IP with the allowlist:

  ```shell
  curl -s https://scalr.io/.well-known/allowlist.txt
  ```

- For testing only, set `allow_all_ingress = true` to accept any IP address.

### Webhook fails with `502`

ECS rejected the task launch. Find the Lambda records of the delivery by the agent task ID, which Scalr sends in the `Idempotency-Key` header:

```shell
aws logs filter-log-events --log-group-name /aws/lambda/scalr-agent \
  --filter-pattern '{ $.idempotency_key = "<agent-task-id>*" }'
```

- `ECS could not launch the task`: the `reason` in the logged `failures` list says why, for example a missing image or no Fargate capacity.
- `ConflictException`: a retry reused the client token with different launch parameters, for example after an apply changed the subnets or the security group. Scalr retries with the same key, so avoid applying while runs are queued.

### Webhook returns `202` but no new task starts

ECS already started a task for this `Idempotency-Key`, and still keeps its token: for 24 hours, or until one hour after the task stopped, whichever comes first. This is expected: Scalr retries reuse the key, and the module starts one task per key. To start a task by hand, send a new key:

```shell
curl -s -X POST "$(tofu output -raw webhook_url)" \
  -H "x-api-key: $(tofu output -raw api_key)" \
  -H "Idempotency-Key: manual-$(date +%s)" \
  -H "Content-Type: application/json" \
  -d '{}'
```

A successful request returns `202` with the ECS task ARN.

### Task stops before the agent runs

The image cannot be pulled, or the task exceeds its CPU or memory limits. Read the stop reason of recent tasks:

```shell
aws ecs list-tasks --cluster scalr-agent-pool-cluster --desired-status STOPPED
aws ecs describe-tasks --cluster scalr-agent-pool-cluster --tasks <task-arn> \
  --query 'tasks[].{task: stoppedReason, containers: containers[].reason}'
```

Check that the tag or digest exists in `agent_image_registry`, and raise `ecs_limit_cpu` or `ecs_limit_memory` if the task ran out of memory. If the container started, check the agent logs in CloudWatch under `/ecs/<ecs_cluster_name>`.

### Agent exits right after it starts

The agent log says `already taken, canceled or finished`. The run was canceled, or another agent took the task, before this container connected. This is expected, and the container stops instead of waiting idle.

### Agent cannot connect to a pool with mTLS

If Scalr rejects the agent, the run can stall in **Planning** or **Applying** without an error. Find the error in the CloudWatch agent logs and look it up in [mTLS troubleshooting](https://docs.scalr.io/docs/mtls#troubleshooting). Cancel the stalled run, fix the cause, then start a new run.

For a revoked certificate issued by the module, [force certificate renewal](#force-certificate-renewal).

### First run is slow with the cache enabled

The agent downloads OpenTofu or Terraform and the providers into the empty EFS cache. Later runs use the cache. See [Cache persistence](#cache-persistence).

## Reference

<!-- BEGIN_TF_DOCS -->
### Requirements

| Name | Version |
| ---- | ------- |
| terraform | >= 1.10 |
| archive | ~> 2.0 |
| aws | ~> 5.76 |
| http | ~> 3.0 |
| scalr | ~> 3.23 |

### Providers

| Name | Version |
| ---- | ------- |
| aws | ~> 5.76 |

### Modules

| Name | Source | Version |
| ---- | ------ | ------- |
| scalr_ips | ../modules/common/scalr-ips | n/a |
| api_gateway | ./modules/api-gateway | n/a |
| networking | ./modules/networking | n/a |
| efs | ./modules/efs | n/a |
| lambda | ./modules/lambda | n/a |
| agent_pool | ../modules/scalr/agent-pool | n/a |
| ecs | ./modules/ecs | n/a |

### Inputs

| Name | Description | Default |
| ---- | ----------- | ------- |
| api_gateway_name | API Gateway REST API name | `"scalr-agent-pool-api"` |
| api_gateway_environment | API Gateway stage name | `"prod"` |
| agent_pool_name | Scalr agent pool name | `"webhook-agent-pool"` |
| allow_all_ingress | Accept webhooks from any IP address instead of the Scalr IP allowlist. Use only for testing | `false` |
| ecs_security_group_name | Security group name of the ECS tasks | `"scalr-agent-ecs-tasks"` |
| ecs_cluster_name | ECS cluster name | `"scalr-agent-pool-cluster"` |
| ecs_task_name | ECS task definition family and agent container name | `"scalr-agent-run"` |
| ecs_limit_cpu | ECS task CPU units (1024 = 1 vCPU) | `4096` |
| ecs_limit_memory | ECS task memory (MB). With 4 vCPU, Fargate accepts 8192 to 30720 | `8192` |
| agent_image_registry | Agent image repository, such as `scalr/agent`. Prefix it with the registry host for a registry other than Docker Hub, such as `ghcr.io/acme/agent`. Set `agent_image_tag` or `agent_image_digest` separately | `"scalr/agent"` |
| agent_image_tag | Agent image tag, such as `x.y.z`. With `latest`, each task pulls the newest agent. See the versioning policy in the README | `"latest"` |
| agent_image_digest | Agent image digest (`sha256:` and 64 lowercase hex digits). Overrides `agent_image_tag` | `null` |
| lambda_function_name | Lambda function name. Its IAM role and policy names start with it | `"scalr-agent"` |
| lambda_handler | Lambda handler | `"lambda_function.lambda_handler"` |
| lambda_runtime | Lambda Python runtime. The handler requires `python3.11` or later | `"python3.13"` |
| lambda_timeout | Lambda timeout (seconds) | `30` |
| lambda_memory_size | Lambda memory (MB) | `128` |
| vpc_name | VPC name. The network and cache resource names start with it | `"scalr-agent"` |
| ecs_task_stop_timeout | Seconds ECS waits for the agent to stop before it kills the container | `120` |
| agent_environment | Extra environment variables for the agent container, such as [agent options](https://docs.scalr.io/docs/configuration). The values are stored in plain text. See [Agent configuration](#agent-configuration) | `{}` |
| scalr_url | Scalr URL for the agent. Without mTLS, the default is `https://<account>.scalr.io`. With mTLS, leave this unset or specify your account's mTLS URL | `null` |
| scalr_agent_cache_enabled | Keep the agent cache on a persistent volume shared by all runs of the pool. See [Cache persistence](#cache-persistence) | `false` |
| scalr_agent_cache_throughput_mode | EFS [throughput mode](https://docs.aws.amazon.com/efs/latest/ug/performance.html#throughput-modes) of the agent cache: `elastic`, `bursting`, or `provisioned` | `"elastic"` |
| scalr_agent_cache_provisioned_throughput | EFS throughput of the agent cache in MiB/s. Required with the `provisioned` mode | `null` |
| scalr_agent_tls | PEM client certificate and private key for [agent mTLS](#agent-mtls). The module stores them in Secrets Manager. They are also kept in the Terraform state | `null` |
| scalr_agent_tls_secrets | Existing Secrets Manager secrets with the PEM client certificate and private key for [agent mTLS](#agent-mtls), and the customer-managed KMS key that encrypts them, if any. Agents started after a secret changes use the new value | `null` |
| scalr_agent_mtls_enabled | Require an mTLS client certificate from the agents of the pool, and issue one for them in the same apply. See [Agent mTLS](#agent-mtls) | `false` |
| scalr_agent_mtls_certificate_validity_days | Validity period in whole days (2 to 730) for certificates issued when `scalr_agent_mtls_enabled` is true. Changing this value replaces the certificate and key | `90` |

### Outputs

| Name | Description |
| ---- | ----------- |
| agent_pool_id | Scalr agent pool ID |
| agent_token | Scalr agent token |
| webhook_url | API Gateway endpoint URL |
| api_key | API key for webhook authentication |
| scalr_allowed_ips | Scalr IP addresses that the API Gateway policy allows |
<!-- END_TF_DOCS -->
