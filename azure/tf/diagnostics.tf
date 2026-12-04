# ---------------
# Diagnostic logging
# ---------------
# Central audit and security logging (NIST 800-53 AU-2/AU-6/AU-12, MCSB LT-3/LT-4). When SRA creates the hub, it also
# creates a Log Analytics workspace there unless existing_log_analytics_workspace_id is set. Without a hub, diagnostic
# settings are created only when existing_log_analytics_workspace_id is set.

locals {
  create_log_analytics       = var.create_hub && var.existing_log_analytics_workspace_id == null
  diagnostics_enabled        = var.create_hub || var.existing_log_analytics_workspace_id != null
  log_analytics_workspace_id = local.create_log_analytics ? azurerm_log_analytics_workspace.hub[0].id : var.existing_log_analytics_workspace_id

  hub_diagnostic_targets = var.create_hub ? merge(
    {
      # Resource-specific tables (AZFWNetworkRule, AZFWApplicationRule, ...) are the recommended format for Firewall.
      hub_firewall = { resource_id = module.hub[0].firewall_id, destination_type = "Dedicated" }
      hub_nsg      = { resource_id = module.hub[0].network_security_group_id }
    },
    var.cmk_enabled ? { hub_key_vault = { resource_id = module.hub[0].key_vault_id } } : {},
    length(module.serverless_workspace) > 0 ? { hub_workspace = { resource_id = module.serverless_workspace[0].id } } : {},
    # Flow logs are audit records (NIST 800-53 AU-9): log reads, writes and deletes against them, including Shared Key use.
    var.flow_logs.enabled ? {
      hub_flow_log_storage_blob = { resource_id = "${module.hub[0].flow_log_storage_account_id}/blobServices/default" }
    } : {},
    length(module.hub_catalog) > 0 ? {
      hub_uc_storage_blob  = { resource_id = "${module.hub_catalog[0].storage_account_id}/blobServices/default" }
      hub_uc_storage_queue = { resource_id = "${module.hub_catalog[0].storage_account_id}/queueServices/default" }
    } : {},
  ) : {}

  spoke_diagnostic_targets = merge(
    {
      spoke_workspace        = { resource_id = module.spoke_workspace.id }
      spoke_uc_storage_blob  = { resource_id = "${module.spoke_catalog.storage_account_id}/blobServices/default" }
      spoke_uc_storage_queue = { resource_id = "${module.spoke_catalog.storage_account_id}/queueServices/default" }
    },
    var.workspace_vnet != null ? { spoke_nsg = { resource_id = module.spoke_network[0].network_security_group_id } } : {},
  )
}

resource "azurerm_log_analytics_workspace" "hub" {
  count = local.create_log_analytics ? 1 : 0

  name                = "log-${var.hub_resource_suffix}"
  location            = var.location
  resource_group_name = azurerm_resource_group.hub[0].name
  sku                 = "PerGB2018"
  retention_in_days   = var.log_analytics_retention_days

  # Microsoft Entra ID only for ingestion and queries; no workspace shared keys.
  local_authentication_enabled = false

  tags = var.tags
}

module "diagnostics" {
  source = "./modules/diagnostic_settings"
  count  = local.diagnostics_enabled ? 1 : 0

  log_analytics_workspace_id = local.log_analytics_workspace_id
  targets                    = merge(local.hub_diagnostic_targets, local.spoke_diagnostic_targets)
}
