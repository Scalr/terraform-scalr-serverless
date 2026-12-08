locals {
  # The image keeps its path without the registry host: "docker.io/scalr/agent:latest" becomes
  # "scalr/agent:latest".
  image_ref       = regex("^[^/]+/(.+)$", var.source_image)[0]
  subscription_id = split("/", azurerm_container_registry.this.id)[2]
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

# Import the image from Docker Hub into ACR so ACI pulls within Azure's network.
resource "terraform_data" "import_image" {
  # A change of refresh_key, such as a new launcher version, imports the image again, so a moving
  # tag such as latest is refreshed.
  triggers_replace = [
    azurerm_container_registry.this.login_server,
    var.source_image,
    var.refresh_key,
  ]

  provisioner "local-exec" {
    # The Azure CLI ignores the ARM_* variables of the azurerm provider. With a service principal
    # in them, such as in a Scalr remote run, the script signs the CLI in with it, in a temporary
    # configuration directory. Otherwise it uses the existing `az login`.
    # The import pulls anonymously from shared Azure addresses, so Docker Hub may throttle it.
    interpreter = ["/bin/sh", "-c"]
    command     = <<-EOT
      set -u
      if [ -n "$${ARM_CLIENT_ID:-}" ] && [ -n "$${ARM_TENANT_ID:-}" ]; then
        oidc_token="$${ARM_OIDC_TOKEN:-}"
        if [ -z "$oidc_token" ] && [ -n "$${ARM_OIDC_TOKEN_FILE_PATH:-}" ]; then
          oidc_token=$(cat "$ARM_OIDC_TOKEN_FILE_PATH") || exit 1
        fi
        if [ -n "$${ARM_CLIENT_SECRET:-}" ] || [ -n "$oidc_token" ]; then
          AZURE_CONFIG_DIR=$(mktemp -d) || exit 1
          export AZURE_CONFIG_DIR
          trap 'rm -rf "$AZURE_CONFIG_DIR"' EXIT
          if [ -n "$${ARM_CLIENT_SECRET:-}" ]; then
            az login --service-principal --username "$ARM_CLIENT_ID" --password "$ARM_CLIENT_SECRET" \
              --tenant "$ARM_TENANT_ID" --allow-no-subscriptions --output none || exit 1
          else
            az login --service-principal --username "$ARM_CLIENT_ID" --federated-token "$oidc_token" \
              --tenant "$ARM_TENANT_ID" --allow-no-subscriptions --output none || exit 1
          fi
        fi
      fi
      for attempt in 1 2 3; do
        az acr import --subscription ${local.subscription_id} --name ${azurerm_container_registry.this.name} \
          --source ${var.source_image} --image ${local.image_ref} --force && exit 0
        echo "Image import attempt $attempt failed" >&2
        [ "$attempt" -lt 3 ] && sleep 30
      done
      exit 1
    EOT
  }
}
