import os
import subprocess
from pathlib import Path

import pytest

IMPORT_IMAGE = Path(__file__).resolve().parents[1] / "azure/modules/registry/import-image.sh"


@pytest.fixture
def import_env(tmp_path: Path) -> dict[str, str]:
    """Record the actual CLI calls without a registry, Azure login or retry delays."""
    az = tmp_path / "az"
    az.write_text("""#!/bin/sh
if [ "$1" = account ]; then exit 0; fi
echo "$@" >> attempts
echo "$SOURCE_TOKEN" >> environment
echo "$(cat)" >> stdin
test "$(wc -l < attempts)" -eq "$SUCCEED_ON"
""")
    az.chmod(0o700)
    sleep = tmp_path / "sleep"
    sleep.write_text("#!/bin/sh\nexit 0\n")
    sleep.chmod(0o700)

    return {
        "PATH": f"{tmp_path}:{os.defpath}",
        "SOURCE_USERNAME": "",
        "SOURCE_TOKEN": "",
        "REGISTRY_NAME": "registry",
        "SUBSCRIPTION_ID": "subscription",
        "SOURCE_IMAGE": "docker.io/scalr/agent:latest",
        "IMAGE_REF": "scalr/agent:latest",
        "SUCCEED_ON": "1",
    }


def test_import_image_retries_with_docker_hub_credentials(
    tmp_path: Path, import_env: dict[str, str]
) -> None:
    """Each import attempt gets the token on stdin, outside the arguments and environment."""
    import_env.update(SOURCE_USERNAME="reader", SOURCE_TOKEN="test-token", SUCCEED_ON="2")

    result = subprocess.run(
        ["/bin/sh", IMPORT_IMAGE], cwd=tmp_path, env=import_env, check=True, capture_output=True
    )

    assert b"test-token" not in result.stdout + result.stderr
    attempts = (tmp_path / "attempts").read_text().splitlines()
    assert len(attempts) == 2
    for command in attempts:
        assert "--image scalr/agent:latest" in command
        assert "--username reader" in command
        assert "--password @-" in command
        assert "test-token" not in command
    assert (tmp_path / "environment").read_text().splitlines() == ["", ""]
    assert (tmp_path / "stdin").read_text().splitlines() == ["test-token", "test-token"]


def test_import_image_with_anonymous_digest(tmp_path: Path, import_env: dict[str, str]) -> None:
    """Import the pinned manifest without adding a tag or passing credentials."""
    image = "scalr/agent@sha256:" + "a" * 64
    import_env.update(SOURCE_IMAGE=f"docker.io/{image}", IMAGE_REF=image)

    subprocess.run(["/bin/sh", IMPORT_IMAGE], cwd=tmp_path, env=import_env, check=True)

    (command,) = (tmp_path / "attempts").read_text().splitlines()
    args = command.split()
    assert args[args.index("--source") + 1] == f"docker.io/{image}"
    assert args[args.index("--repository") + 1] == "scalr/agent"
    assert "--image" not in command
    assert "--username" not in command
    assert "--password" not in command
    assert (tmp_path / "stdin").read_text().splitlines() == [""]


def test_import_image_when_registry_keeps_failing(
    tmp_path: Path, import_env: dict[str, str]
) -> None:
    """Fail the provisioner after three unsuccessful imports."""
    import_env["SUCCEED_ON"] = "4"

    result = subprocess.run(["/bin/sh", IMPORT_IMAGE], cwd=tmp_path, env=import_env, check=False)

    assert result.returncode != 0
    assert len((tmp_path / "attempts").read_text().splitlines()) == 3
