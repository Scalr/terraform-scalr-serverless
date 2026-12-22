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
  triggers_replace = [
    azurerm_container_registry.this.login_server,
    var.source_image,
    var.refresh_key,
  ]

  provisioner "local-exec" {
    interpreter = ["/bin/sh"]
    command     = "${path.module}/import-image.sh"

    environment = {
      SUBSCRIPTION_ID = local.subscription_id
      REGISTRY_NAME   = azurerm_container_registry.this.name
      SOURCE_IMAGE    = var.source_image
      IMAGE_REF       = local.image_ref
      SOURCE_USERNAME = local.has_credentials ? var.source_credentials.username : ""
      SOURCE_TOKEN    = local.has_credentials ? var.source_credentials.token : ""
    }
  }
}
