# Key access is granted with Azure RBAC role assignments (see below). The vault does not use access policies.
resource "azurerm_key_vault" "this" {
  count = var.is_kms_enabled ? 1 : 0

  # name_unique is truncated to 24 characters, which can leave a trailing dash (invalid) for long suffixes.
  name                       = replace(module.naming.key_vault.name_unique, "/-+$/", "")
  location                   = var.location
  resource_group_name        = var.resource_group_name
  tenant_id                  = var.client_config.tenant_id
  purge_protection_enabled   = true
  rbac_authorization_enabled = true

  sku_name                   = "premium"
  soft_delete_retention_days = 90

  # Private by default: the vault is reached through its private endpoint. Azure trusted services (the Databricks
  # control plane, disk encryption sets and storage accounts encrypting with the CMKs) bypass the firewall. Terraform
  # creates keys through the data plane, so if it runs outside the hub VNet, list its public IPs in
  # key_vault_allowed_ip_ranges for the initial deployment and remove them once a private runner is in place.
  public_network_access_enabled = length(var.key_vault_allowed_ip_ranges) > 0

  network_acls {
    default_action = "Deny"
    bypass         = "AzureServices"
    ip_rules       = var.key_vault_allowed_ip_ranges
  }

  tags = var.tags
}

locals {
  # Keys are HSM-backed (premium vault) and rotate automatically. Expiry is not set: the workspaces pin specific key
  # versions, and an expiry date would stop them encrypting new data on that date. Rotation is the control here.
  cmk_key_opts = ["decrypt", "encrypt", "sign", "unwrapKey", "verify", "wrapKey"]
}

# Define a key in the Azure Key Vault for managed services
#trivy:ignore:AVD-AZU-0014
resource "azurerm_key_vault_key" "managed_services" {
  #checkov:skip=CKV_AZURE_40:Keys rotate automatically through rotation_policy; a fixed expiry would break the workspaces that pin key versions
  count = var.is_kms_enabled ? 1 : 0

  name         = "${module.naming.key_vault_key.name}-adb-services"
  key_vault_id = azurerm_key_vault.this[0].id
  key_type     = "RSA-HSM"
  key_size     = 2048
  key_opts     = local.cmk_key_opts

  rotation_policy {
    automatic {
      time_after_creation = var.key_rotation_period
    }
  }

  tags = var.tags

  depends_on = [time_sleep.key_vault_rbac]
}

# Define a key in the Azure Key Vault for managed disks
#trivy:ignore:AVD-AZU-0014
resource "azurerm_key_vault_key" "managed_disk" {
  #checkov:skip=CKV_AZURE_40:Keys rotate automatically through rotation_policy; a fixed expiry would break the workspaces that pin key versions
  count = var.is_kms_enabled ? 1 : 0

  name         = "${module.naming.key_vault_key.name}-adb-disk"
  key_vault_id = azurerm_key_vault.this[0].id
  key_type     = "RSA-HSM"
  key_size     = 2048
  key_opts     = local.cmk_key_opts

  rotation_policy {
    automatic {
      time_after_creation = var.key_rotation_period
    }
  }

  tags = var.tags

  depends_on = [time_sleep.key_vault_rbac]
}

# Define a key in the Azure Key Vault for the Unity Catalog storage accounts
#trivy:ignore:AVD-AZU-0014
resource "azurerm_key_vault_key" "uc_storage" {
  #checkov:skip=CKV_AZURE_40:Keys rotate automatically through rotation_policy; storage follows the latest version
  count = var.is_kms_enabled ? 1 : 0

  name         = "${module.naming.key_vault_key.name}-adb-uc-storage"
  key_vault_id = azurerm_key_vault.this[0].id
  key_type     = "RSA-HSM"
  key_size     = 2048
  key_opts     = ["unwrapKey", "wrapKey"]

  rotation_policy {
    automatic {
      time_after_creation = var.key_rotation_period
    }
  }

  tags = var.tags

  depends_on = [time_sleep.key_vault_rbac]
}

# The identity running Terraform creates and manages the customer-managed keys.
resource "azurerm_role_assignment" "key_vault_terraform" {
  count = var.is_kms_enabled ? 1 : 0

  scope                = azurerm_key_vault.this[0].id
  role_definition_name = "Key Vault Crypto Officer"
  principal_id         = var.client_config.object_id
  description          = "Granted by the Databricks SRA Terraform module to create and manage the customer-managed keys."
}

# The AzureDatabricks first-party application wraps and unwraps the managed services key. The role is scoped to that
# key only, so Databricks cannot use the managed disk or Unity Catalog storage keys.
resource "azurerm_role_assignment" "key_vault_databricks" {
  count = var.is_kms_enabled ? 1 : 0

  scope                = azurerm_key_vault_key.managed_services[0].resource_versionless_id
  role_definition_name = "Key Vault Crypto Service Encryption User"
  principal_id         = var.databricks_app_reg.object_id
  principal_type       = "ServicePrincipal"
  description          = "Granted by the Databricks SRA Terraform module for customer-managed keys for managed services."
}

# Role assignments take time to reach the Key Vault data plane. The keys wait on the Terraform identity's assignment.
# The trigger re-runs the wait if the assignment is replaced, for example when a different identity runs Terraform.
resource "time_sleep" "key_vault_rbac" {
  count = var.is_kms_enabled ? 1 : 0

  create_duration = "60s"

  triggers = {
    terraform = azurerm_role_assignment.key_vault_terraform[0].id
  }
}

# The workspaces that use the managed services key wait on the Databricks assignment through the managed_services_key_id
# output, which depends on this.
resource "time_sleep" "key_vault_databricks_rbac" {
  count = var.is_kms_enabled ? 1 : 0

  create_duration = "60s"

  triggers = {
    databricks = azurerm_role_assignment.key_vault_databricks[0].id
  }
}

resource "azurerm_private_dns_zone" "key_vault" {
  count = var.is_kms_enabled ? 1 : 0

  name                = var.private_dns_zone_names.key_vault
  resource_group_name = var.resource_group_name

  tags = var.tags
}

resource "azurerm_private_endpoint" "key_vault" {
  count = var.is_kms_enabled ? 1 : 0

  name                = "${module.naming.private_endpoint.name}-kv"
  location            = var.location
  resource_group_name = var.resource_group_name
  subnet_id           = module.hub_network.subnet_ids["privatelink"]

  private_service_connection {
    name                           = "keyvault"
    private_connection_resource_id = azurerm_key_vault.this[0].id
    is_manual_connection           = false
    subresource_names              = ["vault"]
  }

  private_dns_zone_group {
    name                 = "keyvault"
    private_dns_zone_ids = [azurerm_private_dns_zone.key_vault[0].id]
  }

  tags = var.tags
}

resource "azurerm_private_dns_zone_virtual_network_link" "key_vault" {
  count = var.is_kms_enabled ? 1 : 0

  name                = "${var.resource_suffix}-keyvault-vnetlink"
  private_dns_zone_id = azurerm_private_dns_zone.key_vault[0].id
  virtual_network_id  = module.hub_network.vnet_id

  tags = var.tags
}
