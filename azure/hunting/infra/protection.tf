# Diagnostic logs for the hunting storage account go to the SRA's Log Analytics workspace, like the SRA's own catalogs.
module "diagnostics" {
  source = "../../tf/modules/diagnostic_settings"
  count  = local.platform.log_analytics_workspace_id != null ? 1 : 0

  log_analytics_workspace_id = local.platform.log_analytics_workspace_id
  targets = {
    hunt_storage_blob  = { resource_id = "${module.hunt_catalog.storage_account_id}/blobServices/default" }
    hunt_storage_queue = { resource_id = "${module.hunt_catalog.storage_account_id}/queueServices/default" }
  }
}

# CanNotDelete lock on the storage account holding every tenant's telemetry. Terraform removes it before destroying
# the account; it depends on everything scoped under the account so that it is removed first.
resource "azurerm_management_lock" "hunt_storage" {
  count = var.resource_lock_enabled ? 1 : 0

  name       = "sra-cannot-delete"
  scope      = module.hunt_catalog.storage_account_id
  lock_level = "CanNotDelete"
  notes      = "Managed hunting telemetry for all tenants."

  depends_on = [module.hunt_catalog, module.diagnostics]
}
