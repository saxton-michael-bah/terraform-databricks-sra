# Define an Azure Databricks access connector resource
resource "azurerm_databricks_access_connector" "unity_catalog" {
  name                = "id-databricks-${var.resource_suffix}"
  resource_group_name = var.resource_group_name
  location            = var.location
  identity {
    type = "SystemAssigned"
  }
  tags = var.tags
}

# Define an Azure Storage Account resource
# AVD-AZU-0010: trusted-service bypass is deliberately off; only the access connector gets in, via a resource instance rule.
# AVD-AZU-0057: classic Storage Analytics logging needs Shared Key, which is disabled; blob and queue diagnostic settings
# send logs to Log Analytics instead (see diagnostics.tf).
#trivy:ignore:AVD-AZU-0010
#trivy:ignore:AVD-AZU-0057
resource "azurerm_storage_account" "unity_catalog" {
  #checkov:skip=CKV_AZURE_36:Trusted service bypass is deliberately off; only the access connector is allowed through a resource instance rule
  #checkov:skip=CKV_AZURE_59:public_network_access is Disabled; the check looks for the AzureRM v4 attribute name
  #checkov:skip=CKV_AZURE_33:Classic Storage Analytics logging needs Shared Key; logs go to Log Analytics through diagnostic settings
  name                              = local.storage_account_name
  resource_group_name               = var.resource_group_name
  location                          = var.location
  account_tier                      = "Standard"
  account_replication_type          = var.storage_account_replication_type
  is_hns_enabled                    = true
  min_tls_version                   = "TLS1_2"
  public_network_access             = "Disabled"
  allow_nested_items_to_be_public   = false
  infrastructure_encryption_enabled = true

  # Microsoft Entra ID only: no account keys, no account-key SAS, no SFTP/local users.
  shared_access_key_enabled       = false
  default_to_oauth_authentication = true
  local_user_enabled              = false

  # Applies to any SAS that is still issued (user delegation SAS): block lifetimes over one day.
  sas_policy {
    expiration_period = "01.00:00:00"
    expiration_action = "Block"
  }

  blob_properties {
    delete_retention_policy {
      days = var.soft_delete_retention_days
    }
    container_delete_retention_policy {
      days = var.soft_delete_retention_days
    }
  }

  identity {
    type = "SystemAssigned"
  }

  network_rules {
    default_action = "Deny"
    bypass         = ["None"]
    private_link_access {
      endpoint_resource_id = azurerm_databricks_access_connector.unity_catalog.id
    }
  }

  tags = var.tags

  lifecycle {
    # The CMK is managed by azurerm_storage_account_customer_managed_key below.
    ignore_changes = [customer_managed_key]
  }
}

# The storage account's identity wraps and unwraps the customer-managed key. The role is scoped to that key only (its
# Azure resource ID, built from the vault ID and the key name in the key URL), not the whole vault.
resource "azurerm_role_assignment" "uc_storage_cmk" {
  count = var.cmk.enabled ? 1 : 0

  scope                = "${var.cmk.key_vault_id}/keys/${regex("/keys/([^/]+)", var.cmk.key_id)[0]}"
  role_definition_name = "Key Vault Crypto Service Encryption User"
  principal_id         = azurerm_storage_account.unity_catalog.identity[0].principal_id
  principal_type       = "ServicePrincipal"
  description          = "Granted by the Databricks SRA Terraform module for the Unity Catalog storage customer-managed key."
}

# Role assignments take time to reach the Key Vault data plane.
resource "time_sleep" "uc_storage_cmk_rbac" {
  count = var.cmk.enabled ? 1 : 0

  create_duration = "60s"

  triggers = {
    role_assignment = azurerm_role_assignment.uc_storage_cmk[0].id
  }
}

# A versionless key ID makes the storage account follow the key's automatic rotation.
resource "azurerm_storage_account_customer_managed_key" "unity_catalog" {
  count = var.cmk.enabled ? 1 : 0

  storage_account_id = azurerm_storage_account.unity_catalog.id
  key_vault_key_id   = var.cmk.key_id

  depends_on = [time_sleep.uc_storage_cmk_rbac]
}

# Define an Azure Storage Container resource
resource "azurerm_storage_container" "unity_catalog" {
  #checkov:skip=CKV2_AZURE_21:Classic Storage Analytics logging needs Shared Key; logs go to Log Analytics through diagnostic settings
  name                  = var.storage_container_name
  storage_account_id    = azurerm_storage_account.unity_catalog.id
  container_access_type = "private"
}

# Define an Azure role assignment resource
resource "azurerm_role_assignment" "blob_data_contrib" {
  scope                = azurerm_storage_account.unity_catalog.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = local.access_connector_mi_id
}

resource "azurerm_role_assignment" "queue_contrib" {
  scope                = azurerm_storage_account.unity_catalog.id
  role_definition_name = "Storage Queue Data Contributor"
  principal_id         = local.access_connector_mi_id
}

resource "azurerm_role_assignment" "event_contrib" {
  scope                = azurerm_storage_account.unity_catalog.id
  role_definition_name = "EventGrid EventSubscription Contributor"
  principal_id         = local.access_connector_mi_id
}

