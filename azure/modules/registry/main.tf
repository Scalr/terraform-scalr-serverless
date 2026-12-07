locals {
  # e.g. "docker.io/scalr/agent:latest" → "scalr/agent:latest"
  image_ref = replace(var.source_image, "docker.io/", "")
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
  # A new launcher version imports the image again, so an upgrade also refreshes a moving tag
  # such as latest.
  triggers_replace = [
    azurerm_container_registry.this.login_server,
    var.source_image,
    var.refresh_key,
  ]

  provisioner "local-exec" {
    # The import pulls anonymously from shared Azure addresses, so Docker Hub may throttle it.
    interpreter = ["/bin/sh", "-c"]
    command     = <<-EOT
      for attempt in 1 2 3; do
        az acr import --name ${azurerm_container_registry.this.name} --source ${var.source_image} --image ${local.image_ref} --force && exit 0
        echo "Image import attempt $attempt failed" >&2
        [ "$attempt" -lt 3 ] && sleep 30
      done
      exit 1
    EOT
  }
}
