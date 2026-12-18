locals {
  # The image keeps its path without the registry host: "docker.io/scalr/agent:latest" becomes
  # "scalr/agent:latest".
  image_ref       = regex("^[^/]+/(.+)$", var.source_image)[0]
  subscription_id = split("/", azurerm_container_registry.this.id)[2]
  has_credentials = nonsensitive(var.source_credentials != null)
}

resource "azurerm_container_registry" "this" {
  name                          = substr(replace(lower("${var.name}acr"), "-", ""), 0, 50)
  resource_group_name           = var.resource_group_name
  location                      = var.location
  sku                           = "Basic"
  admin_enabled                 = true
  public_network_access_enabled = true
  # checkov:skip=CKV_AZURE_137:Admin account required for Container Apps registry auth
  # checkov:skip=CKV_AZURE_139:Public network needed — private endpoint requires Premium SKU
  # checkov:skip=CKV_AZURE_163:Vulnerability scanning requires Microsoft Defender for Containers
  # checkov:skip=CKV_AZURE_164:Content trust requires Premium SKU
  # checkov:skip=CKV_AZURE_165:Geo-replication requires Premium SKU
  # checkov:skip=CKV_AZURE_166:Quarantine requires Premium SKU
  # checkov:skip=CKV_AZURE_167:Retention policy requires Basic or higher but is not critical for a mirror registry
  # checkov:skip=CKV_AZURE_233:Zone redundancy requires Premium SKU
  # checkov:skip=CKV_AZURE_237:Dedicated data endpoints require Premium SKU
}

# Import the image into ACR so the Container Apps job pulls from Azure.
resource "terraform_data" "import_image" {
  # A change of refresh_key, such as a new day, imports the image again, so a moving tag such as
  # latest is refreshed.
  triggers_replace = [
    azurerm_container_registry.this.login_server,
    var.source_image,
    var.refresh_key,
  ]

  provisioner "local-exec" {
    # The Azure CLI ignores the ARM_* variables of the azurerm provider. With a service principal
    # in them, such as in a Scalr remote run, the script signs the CLI in with it, in a temporary
    # configuration directory. Otherwise it uses the existing `az login`.
    # The credential goes to az as a file (@path), so it does not show in the process list. The
    # temporary directory also holds the session that az stores, and the script removes it on exit.
    interpreter = ["/bin/sh", "-c"]
    environment = {
      SUBSCRIPTION_ID = local.subscription_id
      REGISTRY_NAME   = azurerm_container_registry.this.name
      SOURCE_IMAGE    = var.source_image
      IMAGE_REF       = local.image_ref
      SOURCE_USERNAME = local.has_credentials ? var.source_credentials.username : ""
      SOURCE_TOKEN    = local.has_credentials ? var.source_credentials.token : ""
    }
    command = <<-EOT
      set -u
      source_token=$SOURCE_TOKEN
      unset SOURCE_TOKEN
      if [ -n "$${ARM_CLIENT_ID:-}" ] && [ -n "$${ARM_TENANT_ID:-}" ]; then
        credential_flag=""
        if [ -n "$${ARM_CLIENT_SECRET:-}" ]; then
          credential_flag="--password"
          credential="$ARM_CLIENT_SECRET"
        elif [ -n "$${ARM_OIDC_TOKEN:-}" ]; then
          credential_flag="--federated-token"
          credential="$ARM_OIDC_TOKEN"
        elif [ -n "$${ARM_OIDC_TOKEN_FILE_PATH:-}" ]; then
          credential_flag="--federated-token"
          credential=$(cat "$ARM_OIDC_TOKEN_FILE_PATH") || exit 1
        fi
        if [ -n "$credential_flag" ]; then
          umask 077
          AZURE_CONFIG_DIR=$(mktemp -d) || exit 1
          export AZURE_CONFIG_DIR
          trap 'rm -rf "$AZURE_CONFIG_DIR"' EXIT
          trap 'exit 1' HUP INT TERM
          printf '%s' "$credential" > "$AZURE_CONFIG_DIR/credential" || exit 1
          unset credential
          az login --service-principal --username "$ARM_CLIENT_ID" "$credential_flag" "@$AZURE_CONFIG_DIR/credential" \
            --tenant "$ARM_TENANT_ID" --allow-no-subscriptions --output none || exit 1
          rm -f "$AZURE_CONFIG_DIR/credential"
        fi
      fi
      if ! az account show --output none >/dev/null 2>&1; then
        echo "The Azure CLI is not signed in, so the agent image cannot be imported." >&2
        echo "On your machine, run 'az login'. In a Scalr workspace, enable 'Export provider configuration as shell variables into the run pipeline' on the Azure provider configuration." >&2
        echo "See https://github.com/Scalr/terraform-scalr-serverless/blob/main/azure/README.md#apply-fails-while-importing-the-agent-image" >&2
        exit 1
      fi
      # Import a pinned manifest without adding a tag to it.
      case "$IMAGE_REF" in
        *@*) set -- --repository "$${IMAGE_REF%@*}" ;;
        *)   set -- --image "$IMAGE_REF" ;;
      esac
      # The Azure CLI reads @- from stdin. Keep the token out of the command line on every attempt.
      if [ -n "$SOURCE_USERNAME" ]; then
        set -- "$@" --username "$SOURCE_USERNAME" --password @-
      fi
      for attempt in 1 2 3; do
        printf '%s' "$source_token" | az acr import --subscription "$SUBSCRIPTION_ID" --name "$REGISTRY_NAME" \
          --source "$SOURCE_IMAGE" --force "$@" && exit 0
        echo "Image import attempt $attempt failed" >&2
        [ "$attempt" -lt 3 ] && sleep 30
      done
      exit 1
    EOT
  }
}
