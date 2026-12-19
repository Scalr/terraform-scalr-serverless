#!/bin/sh
set -eu

# The CLI ignores the provider's ARM_* variables. Reuse the current az login
# unless the provider supplied a service principal and its credentials.
login_with_service_principal() {
    if [ -z "${ARM_CLIENT_ID:-}" ] || [ -z "${ARM_TENANT_ID:-}" ]; then
        return 0
    fi

    if [ -n "${ARM_CLIENT_SECRET:-}" ]; then
        credential_flag=--password
        credential=$ARM_CLIENT_SECRET
    elif [ -n "${ARM_OIDC_TOKEN:-}" ]; then
        credential_flag=--federated-token
        credential=$ARM_OIDC_TOKEN
    elif [ -n "${ARM_OIDC_TOKEN_FILE_PATH:-}" ]; then
        credential_flag=--federated-token
        credential=$(cat "$ARM_OIDC_TOKEN_FILE_PATH")
    else
        return 0
    fi

    # Keep the credential out of argv and isolate the CLI session from the user's.
    umask 077
    AZURE_CONFIG_DIR=$(mktemp -d)
    export AZURE_CONFIG_DIR
    trap 'rm -rf "$AZURE_CONFIG_DIR"' EXIT
    trap 'exit 1' HUP INT TERM
    printf '%s' "$credential" > "$AZURE_CONFIG_DIR/credential"
    unset credential ARM_CLIENT_SECRET ARM_OIDC_TOKEN
    echo "Signing in to Azure CLI with service principal..." >&2
    az login --service-principal --username "$ARM_CLIENT_ID" \
        "$credential_flag" "@$AZURE_CONFIG_DIR/credential" \
        --tenant "$ARM_TENANT_ID" --allow-no-subscriptions --output none
    rm -f "$AZURE_CONFIG_DIR/credential"
}

registry_token=$SOURCE_TOKEN
unset SOURCE_TOKEN
login_with_service_principal
if ! az account show --output none >/dev/null 2>&1; then
    echo "Cannot import agent image: Azure CLI is not signed in" >&2
    echo "On your machine, run 'az login'. In a Scalr workspace, enable 'Export provider configuration as shell variables into the run pipeline' on the Azure provider configuration." >&2
    echo "See https://github.com/Scalr/terraform-scalr-serverless/blob/main/azure/README.md#apply-fails-while-importing-the-agent-image" >&2
    exit 1
fi

# Import a pinned manifest without adding a tag to it.
case "$IMAGE_REF" in
    *@*) set -- --repository "${IMAGE_REF%@*}" ;;
    *)   set -- --image "$IMAGE_REF" ;;
esac
# The Azure CLI reads @- from stdin. Supply the token on every attempt.
if [ -n "$SOURCE_USERNAME" ]; then
    set -- "$@" --username "$SOURCE_USERNAME" --password @-
fi

max_attempts=3
retry_delay_seconds=30
for attempt in 1 2 3; do
    if printf '%s' "$registry_token" | az acr import --subscription "$SUBSCRIPTION_ID" \
        --name "$REGISTRY_NAME" --source "$SOURCE_IMAGE" --force "$@"; then
        exit 0
    fi
    if [ "$attempt" -lt "$max_attempts" ]; then
        echo "Retrying agent image import: attempt failed attempt=$attempt max_attempts=$max_attempts retry_delay_seconds=$retry_delay_seconds" >&2
        sleep "$retry_delay_seconds"
    fi
done
echo "Agent image import failed: no attempts left max_attempts=$max_attempts" >&2
exit 1
