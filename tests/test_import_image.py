import os
import subprocess
from pathlib import Path

IMPORT_IMAGE = Path(__file__).resolve().parents[1] / "azure/modules/registry/import-image.sh"


def test_import_image_retries_with_docker_hub_credentials(tmp_path: Path) -> None:
    """Each import attempt gets the token on stdin, outside the arguments and environment."""
    az = tmp_path / "az"
    az.write_text("""#!/bin/sh
if [ "$1" = account ]; then exit 0; fi
echo "$@" >> attempts
echo "$SOURCE_TOKEN" >> environment
echo "$(cat)" >> stdin
test "$(wc -l < attempts)" -eq 2
""")
    az.chmod(0o700)
    sleep = tmp_path / "sleep"
    sleep.write_text("#!/bin/sh\nexit 0\n")
    sleep.chmod(0o700)

    subprocess.run(
        ["/bin/sh", IMPORT_IMAGE],
        cwd=tmp_path,
        env={
            "PATH": f"{tmp_path}:{os.defpath}",
            "SOURCE_USERNAME": "reader",
            "SOURCE_TOKEN": "test-token",
            "REGISTRY_NAME": "registry",
            "SUBSCRIPTION_ID": "subscription",
            "SOURCE_IMAGE": "docker.io/scalr/agent:latest",
            "IMAGE_REF": "scalr/agent:latest",
        },
        check=True,
    )

    attempts = (tmp_path / "attempts").read_text().splitlines()
    assert len(attempts) == 2
    for command in attempts:
        assert "--username reader" in command
        assert "--password @-" in command
        assert "test-token" not in command
    assert (tmp_path / "environment").read_text().splitlines() == ["", ""]
    assert (tmp_path / "stdin").read_text().splitlines() == ["test-token", "test-token"]
