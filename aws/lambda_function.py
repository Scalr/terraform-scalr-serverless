"""AWS Lambda handler that starts an ECS Fargate task for each Scalr webhook delivery."""

from __future__ import annotations

import base64
import binascii
import hashlib
import json
import logging
import os
import re
from typing import TYPE_CHECKING, TypedDict

import boto3
from botocore.config import Config
from botocore.exceptions import BotoCoreError, ClientError

if TYPE_CHECKING:
    from types_boto3_ecs import ECSClient
    from types_boto3_ecs.type_defs import KeyValuePairTypeDef, RunTaskRequestTypeDef, TagTypeDef

LOG = logging.getLogger(__name__)

LAUNCHER_VERSION = "0.2.0"
"""The launcher contract version this launcher implements, reported in the Scalr-Launcher-Version
response header. See https://docs.scalr.io/docs/serverless-webhooks#launcher-contract-versions."""
LAUNCHER_TYPE = "scalr-aws-lambda"
"""Reported to Scalr in the Scalr-Launcher-Type response header: the service that runs the
launcher."""

AGENT_OPTION_NAME_PATTERN = re.compile(r"SCALR_AGENT_DEDICATED_[A-Z0-9_]+")
"""The agent options a webhook may set: only the options about the agent task the agent is
dedicated to. Any other option could point the agent, which holds the pool token, at another
server or change how it trusts one."""

RUN_TAG_KEYS = {
    "run_id": "scalr.io/run-id",
    "task_id": "scalr.io/agent.task-id",
    "workspace_id": "scalr.io/workspace-id",
    "environment_id": "scalr.io/environment-id",
    "action": "scalr.io/action",
}
"""Webhook payload fields that tag the ECS task, keyed like the agent's Kubernetes Job labels."""
TAG_VALUE_PATTERN = re.compile(r"[\w .:/=+@-]{1,256}")
"""The tag values ECS accepts. RunTask fails on any other value, so such a tag is left out."""
STARTED_BY_PATTERN = re.compile(r"[A-Za-z0-9_-]{1,36}")
"""The `startedBy` values ECS accepts."""

# One short attempt keeps the response within Scalr's 15-second webhook timeout.
ECS_CLIENT: ECSClient = boto3.client(
    "ecs",
    config=Config(connect_timeout=2, read_timeout=5, retries={"total_max_attempts": 1}),
)


class ApiGatewayProxyEvent(TypedDict, total=False):
    """The part of an API Gateway REST proxy event that the handler reads."""

    headers: dict[str, str] | None
    body: str | None
    isBase64Encoded: bool


class TaskRequestedBody(TypedDict):
    """The response body when ECS accepts the launch."""

    taskArn: str


class WebhookErrorBody(TypedDict):
    """The response body when the webhook is rejected or the launch fails."""

    error: str


class ApiGatewayProxyResponse(TypedDict):
    """The response that API Gateway expects from a REST proxy integration."""

    statusCode: int
    headers: dict[str, str]
    body: str


def build_response(
    status_code: int, body: TaskRequestedBody | WebhookErrorBody
) -> ApiGatewayProxyResponse:
    """Return an API Gateway response with a JSON body and the launcher headers."""
    return {
        "statusCode": status_code,
        "headers": {
            "Content-Type": "application/json",
            "Scalr-Launcher-Type": LAUNCHER_TYPE,
            "Scalr-Launcher-Version": LAUNCHER_VERSION,
        },
        "body": json.dumps(body),
    }


def parse_webhook_payload(event: ApiGatewayProxyEvent) -> dict[str, object]:
    """Return the webhook JSON payload, or an empty one when the body is not a JSON object."""
    body = event.get("body") or "{}"
    try:
        if event.get("isBase64Encoded"):
            body = base64.b64decode(body).decode()
        payload = json.loads(body)
    except (binascii.Error, UnicodeDecodeError, ValueError):
        return {}
    return payload if isinstance(payload, dict) else {}


def build_agent_environment(payload: dict[str, object]) -> list[KeyValuePairTypeDef]:
    """Return the agent options from the webhook's `agent_environment` that may be set."""
    options = payload.get("agent_environment") or {}
    if not isinstance(options, dict):
        return []

    environment: list[KeyValuePairTypeDef] = []
    for name, value in options.items():
        if not AGENT_OPTION_NAME_PATTERN.fullmatch(name) or not isinstance(value, str):
            LOG.warning("Ignored agent option from the webhook", extra={"option_name": name})
            continue
        environment.append({"name": name, "value": value})
    return environment


def build_run_tags(payload: dict[str, object]) -> list[TagTypeDef]:
    """Return ECS task tags for the run IDs in the webhook payload that ECS accepts as values."""
    return [
        {"key": key, "value": value}
        for field, key in RUN_TAG_KEYS.items()
        if isinstance(value := payload.get(field), str) and TAG_VALUE_PATTERN.fullmatch(value)
    ]


def build_run_task_request(
    idempotency_key: str, payload: dict[str, object]
) -> RunTaskRequestTypeDef:
    """Build the Fargate launch request for one webhook delivery."""
    request: RunTaskRequestTypeDef = {
        "cluster": os.environ["CLUSTER"],
        "taskDefinition": os.environ["TASK_DEFINITION"],
        "launchType": "FARGATE",
        "count": 1,
        # ECS returns the original task for a token it has already accepted.
        "clientToken": hashlib.sha256(idempotency_key.encode()).hexdigest(),
        "networkConfiguration": {
            "awsvpcConfiguration": {
                "subnets": os.environ["SUBNET_IDS"].split(","),
                "securityGroups": [os.environ["SECURITY_GROUP"]],
                "assignPublicIp": "ENABLED",
            }
        },
        "overrides": {},
    }
    # Scalr passes agent options, such as SCALR_AGENT_DEDICATED_TASK_ID, with each webhook.
    if environment := build_agent_environment(payload):
        request["overrides"] = {
            "containerOverrides": [
                {"name": os.environ["CONTAINER_NAME"], "environment": environment}
            ]
        }
    # Tags and `startedBy` find a run's task: `aws ecs list-tasks --started-by <run ID>`.
    run_id = payload.get("run_id")
    if isinstance(run_id, str) and STARTED_BY_PATTERN.fullmatch(run_id):
        request["startedBy"] = run_id
    if tags := build_run_tags(payload):
        request["tags"] = tags
    return request


def lambda_handler(event: ApiGatewayProxyEvent, _context: object) -> ApiGatewayProxyResponse:
    """Request one ECS task per Idempotency-Key and return 202 once ECS accepts the launch."""
    # Header names are case-insensitive, and API Gateway keeps the sender's casing.
    headers = {name.lower(): value for name, value in (event.get("headers") or {}).items()}
    idempotency_key = headers.get("idempotency-key")
    if not idempotency_key:
        LOG.warning("Rejected webhook without Idempotency-Key")
        return build_response(400, {"error": "Idempotency-Key header is required"})

    request = build_run_task_request(idempotency_key, parse_webhook_payload(event))
    log_fields = {"idempotency_key": idempotency_key, "run_id": request.get("startedBy")}
    try:
        result = ECS_CLIENT.run_task(**request)
    except (BotoCoreError, ClientError):
        LOG.exception("ECS RunTask request failed", extra=log_fields)
        return build_response(502, {"error": "ECS RunTask request failed"})

    failures = result.get("failures", [])
    tasks = result.get("tasks", [])
    task_arn = tasks[0].get("taskArn") if tasks else None
    if failures or not task_arn:
        LOG.error("ECS could not launch the task", extra={**log_fields, "failures": failures})
        return build_response(502, {"error": "ECS could not launch the task"})

    LOG.info("ECS task requested", extra={**log_fields, "task_arn": task_arn})
    return build_response(202, {"taskArn": task_arn})
