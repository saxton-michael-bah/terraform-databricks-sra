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

# Spoke workspace admins are inside the all-tenant boundary (see README): they can grant themselves any secret scope,
# including the ingest app's. This narrows what else they can do as the pipeline identity: they can no longer create
# tokens for hunt-platform or set a job to run as it unless they hold the Service Principal User role on it.
resource "databricks_restrict_workspace_admins_setting" "this" {
  provider = databricks.workspace

  restrict_workspace_admins {
    status = "RESTRICT_TOKENS_AND_JOB_RUN_AS"
  }
}

# The platform never runs classic compute, and the SRA spoke is serverless-only, so Azure already rejects clusters there.
# Defence in depth for any other workspace in the account: the default Personal Compute policy (ON) lets every user
# create a single-node classic cluster. DELEGATE removes that default; grant the policy to nobody.
resource "databricks_account_setting_v2" "personal_compute" {
  provider = databricks.account

  name = "personal_compute"
  personal_compute = {
    value = "DELEGATE"
  }
}
