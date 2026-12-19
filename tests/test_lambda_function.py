import base64
import hashlib
import json
from collections.abc import Iterator
from pathlib import Path

import pytest
from botocore.stub import Stubber

import lambda_function

RUN_TASK_REQUEST = {
    "cluster": "cluster",
    "taskDefinition": "task-definition",
    "launchType": "FARGATE",
    "count": 1,
    "clientToken": hashlib.sha256(b"task-1").hexdigest(),
    "networkConfiguration": {
        "awsvpcConfiguration": {
            "subnets": ["subnet-a", "subnet-b"],
            "securityGroups": ["sg"],
            "assignPublicIp": "ENABLED",
        }
    },
    "overrides": {},
}
TASK_ARN = "arn:aws:ecs:us-east-1:123456789012:task/cluster/1"


@pytest.fixture
def ecs() -> Iterator[Stubber]:
    """Stub the ECS client and fail the test when a stubbed response is left unused."""
    with Stubber(lambda_function.ECS_CLIENT) as stubber:
        yield stubber
        stubber.assert_no_pending_responses()


def call_handler(headers: dict[str, str] | None, **event: object) -> tuple[int, dict]:
    """Call the handler, check the launcher headers, and return the status code and the body."""
    response = lambda_function.lambda_handler({"headers": headers, **event}, None)
    assert response["headers"]["Scalr-Launcher-Version"] == lambda_function.LAUNCHER_VERSION
    assert response["headers"]["Scalr-Launcher-Type"] == "scalr-aws-lambda"
    return response["statusCode"], json.loads(response["body"])


@pytest.mark.parametrize("header_name", ["Idempotency-Key", "idempotency-key", "IDEMPOTENCY-KEY"])
def test_starts_agent_without_options_when_webhook_has_none(ecs: Stubber, header_name: str) -> None:
    """A webhook without agent options starts a task, with any casing of the header name."""
    ecs.add_response(
        "run_task", {"tasks": [{"taskArn": TASK_ARN}], "failures": []}, RUN_TASK_REQUEST
    )

    assert call_handler({header_name: "task-1"}) == (202, {"taskArn": TASK_ARN})


@pytest.mark.parametrize("is_base64", [False, True])
def test_sets_agent_options_from_webhook(ecs: Stubber, is_base64: bool) -> None:
    """Only the dedicated agent options of the webhook reach the agent container."""
    body = json.dumps(
        {
            "task_id": "atask-1",
            "agent_environment": {
                "SCALR_AGENT_DEDICATED_TASK_ID": "atask-1",
                "SCALR_AGENT_TOKEN": "other-pool-token",
                "SCALR_AGENT_SINGLE": "false",
                "SCALR_AGENT_TLS_CERT": "other-certificate",
                "SCALR_AGENT_TLS_KEY": "other-key",
                "SCALR_AGENT_TLS_KEY_FILE": "/tmp/other.key",
                "SCALR_AGENT_URL": "https://attacker.example",
                "SCALR_AGENT_CA_CERT": "/tmp/attacker-ca.pem",
                "SCALR_URL": "https://attacker.example",
                "SCALR_AGENT_DEDICATED_DEBUG": True,
            },
        }
    )
    if is_base64:
        body = base64.b64encode(body.encode()).decode()
    ecs.add_response(
        "run_task",
        {"tasks": [{"taskArn": TASK_ARN}], "failures": []},
        {
            **RUN_TASK_REQUEST,
            "tags": [{"key": "scalr.io/agent.task-id", "value": "atask-1"}],
            "overrides": {
                "containerOverrides": [
                    {
                        "name": "scalr-agent",
                        "environment": [
                            {"name": "SCALR_AGENT_DEDICATED_TASK_ID", "value": "atask-1"}
                        ],
                    }
                ]
            },
        },
    )

    assert call_handler({"Idempotency-Key": "task-1"}, body=body, isBase64Encoded=is_base64) == (
        202,
        {"taskArn": TASK_ARN},
    )


def test_labels_task_with_run_ids(ecs: Stubber) -> None:
    """The task gets the run ID as `startedBy` and a tag for each ID in the webhook."""
    body = json.dumps(
        {
            "task_id": "atask-1",
            "action": "plan",
            "run_id": "run-1",
            "workspace_id": "ws-1",
            "environment_id": "env-1",
        }
    )
    ecs.add_response(
        "run_task",
        {"tasks": [{"taskArn": TASK_ARN}], "failures": []},
        {
            **RUN_TASK_REQUEST,
            "startedBy": "run-1",
            "tags": [
                {"key": "scalr.io/run-id", "value": "run-1"},
                {"key": "scalr.io/agent.task-id", "value": "atask-1"},
                {"key": "scalr.io/workspace-id", "value": "ws-1"},
                {"key": "scalr.io/environment-id", "value": "env-1"},
                {"key": "scalr.io/action", "value": "plan"},
            ],
        },
    )

    assert call_handler({"Idempotency-Key": "task-1"}, body=body) == (202, {"taskArn": TASK_ARN})


def test_skips_run_ids_that_ecs_rejects(ecs: Stubber) -> None:
    """A value that ECS rejects as a tag or as `startedBy` is left out."""
    body = json.dumps({"run_id": "run-" + "x" * 40, "workspace_id": "ws#1", "action": 1})
    ecs.add_response(
        "run_task",
        {"tasks": [{"taskArn": TASK_ARN}], "failures": []},
        {**RUN_TASK_REQUEST, "tags": [{"key": "scalr.io/run-id", "value": "run-" + "x" * 40}]},
    )

    assert call_handler({"Idempotency-Key": "task-1"}, body=body) == (202, {"taskArn": TASK_ARN})


@pytest.mark.parametrize("body", ["not json", "[]", '{"agent_environment": []}'])
def test_ignores_malformed_webhook_body(ecs: Stubber, body: str) -> None:
    """A body that is not a JSON object still starts a task, without options."""
    ecs.add_response(
        "run_task", {"tasks": [{"taskArn": TASK_ARN}], "failures": []}, RUN_TASK_REQUEST
    )

    assert call_handler({"Idempotency-Key": "task-1"}, body=body) == (202, {"taskArn": TASK_ARN})


@pytest.mark.parametrize("headers", [None, {}, {"Idempotency-Key": ""}])
def test_rejects_request_without_idempotency_key(
    ecs: Stubber, headers: dict[str, str] | None
) -> None:
    """A request without an Idempotency-Key value gets 400 and starts no task."""
    assert call_handler(headers) == (400, {"error": "Idempotency-Key header is required"})


@pytest.mark.parametrize(
    "response",
    [
        pytest.param({"tasks": [], "failures": [{"reason": "RESOURCE:MEMORY"}]}, id="failure"),
        pytest.param({"tasks": [], "failures": []}, id="no-task"),
        pytest.param({"tasks": [{}], "failures": []}, id="no-task-arn"),
        pytest.param({}, id="empty-response"),
    ],
)
def test_launch_failure_returns_502(ecs: Stubber, response: dict[str, object]) -> None:
    """Return 502 so Scalr can retry when ECS does not confirm a task launch."""
    ecs.add_response("run_task", response, RUN_TASK_REQUEST)

    assert call_handler({"Idempotency-Key": "task-1"}) == (
        502,
        {"error": "ECS could not launch the task"},
    )


@pytest.mark.parametrize("error_code", ["ConflictException", "ServerException"])
def test_ecs_error_returns_502(ecs: Stubber, error_code: str) -> None:
    """A failed RunTask request returns 502, so Scalr retries the delivery."""
    ecs.add_client_error("run_task", service_error_code=error_code)

    assert call_handler({"Idempotency-Key": "task-1"}) == (
        502,
        {"error": "ECS RunTask request failed"},
    )


def test_launcher_version_is_the_same_on_aws_and_azure() -> None:
    """Both launchers report the same launcher contract version."""
    azure_root = (Path(__file__).parent.parent / "azure/main.tf").read_text()

    assert f'launcher_version = "{lambda_function.LAUNCHER_VERSION}"' in azure_root, (
        f"LAUNCHER_VERSION in aws/lambda_function.py is {lambda_function.LAUNCHER_VERSION}, but "
        "launcher_version in azure/main.tf differs. Both implement one launcher contract version."
    )
