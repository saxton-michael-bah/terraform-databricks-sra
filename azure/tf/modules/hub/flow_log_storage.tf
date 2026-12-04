# Storage account for virtual network flow logs (NIST 800-53 AU-12, SI-4; MCSB LT-4). Network Watcher writes to it as an
# Azure trusted service. It does not support Microsoft Entra ID authentication for this, and rotating the account keys
# breaks flow logs until they are re-enabled, so Shared Key stays enabled on this account only. Nothing else uses it.
# AVD-AZU-0057 (classic Storage Analytics logging) is replaced by blob diagnostic settings to Log Analytics; see diagnostics.tf.
#trivy:ignore:AVD-AZU-0057
resource "azurerm_storage_account" "flow_logs" {
  #checkov:skip=CKV_AZURE_33:Queue logging does not apply; this account only holds flow log blobs
  #checkov:skip=CKV_AZURE_59:The public endpoint must stay on for the trusted-service exception; the firewall denies everything else
  #checkov:skip=CKV2_AZURE_40:Network Watcher writes flow logs with the account key; Entra ID is not supported for this
  #checkov:skip=CKV2_AZURE_1:Microsoft-managed keys; flow logs contain network metadata only
  #checkov:skip=CKV2_AZURE_33:Network Watcher writes as a trusted service; a private endpoint is not used by it
  count = var.flow_log_storage_enabled ? 1 : 0

  # The naming module truncates to the 24-character storage account limit, so truncate to 22 before appending "fl".
  name                     = "${substr(module.naming.storage_account.name_unique, 0, 22)}fl"
  resource_group_name      = var.resource_group_name
  location                 = var.location
  account_tier             = "Standard"
  account_replication_type = var.storage_replication_type
  min_tls_version          = "TLS1_2"
  # The trusted-service exception is part of the public endpoint's firewall, so the endpoint stays on and the firewall
  # denies everything except trusted Azure services. Disabling it would also block Network Watcher.
  public_network_access             = "Enabled"
  allow_nested_items_to_be_public   = false
  infrastructure_encryption_enabled = true
  shared_access_key_enabled         = true
  default_to_oauth_authentication   = true
  local_user_enabled                = false

  sas_policy {
    expiration_period = "01.00:00:00"
    expiration_action = "Block"
  }

  blob_properties {
    delete_retention_policy {
      days = 30
    }
    container_delete_retention_policy {
      days = 30
    }
  }

  network_rules {
    default_action = "Deny"
    bypass         = ["AzureServices"]
  }

  tags = var.tags
}
