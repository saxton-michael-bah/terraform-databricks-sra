# Multi-tenant Entra application that reads customer event hubs. Each customer creates its service principal in their
# own tenant and grants it Azure Event Hubs Data Receiver on one event hub (see ../ONBOARDING.md). The customer can
# revoke it at any time; this platform never holds a role in the customer's subscription.
resource "azuread_application" "ingest" {
  display_name     = var.ingest_app_display_name
  sign_in_audience = "AzureADMultipleOrgs"
}

resource "time_rotating" "ingest_secret" {
  rotation_days = var.ingest_secret_rotation_days
}

# The secret is stored in Terraform state (mark the state backend as sensitive) and in a Databricks secret scope that
# only the platform service principal can read. Prefer a certificate or federated credential once the pipeline
# supports it.
resource "azuread_application_password" "ingest" {
  application_id = azuread_application.ingest.id
  display_name   = "databricks-hunt-ingest"
  end_date       = timeadd(time_rotating.ingest_secret.rotation_rfc3339, "720h")

  rotate_when_changed = {
    rotation = time_rotating.ingest_secret.id
  }
}

resource "databricks_secret_scope" "hunting" {
  provider = databricks.workspace
  name     = "hunting"
}

resource "databricks_secret" "ingest_client_secret" {
  provider     = databricks.workspace
  scope        = databricks_secret_scope.hunting.name
  key          = "ingest-client-secret"
  string_value = azuread_application_password.ingest.value
}

resource "databricks_secret_acl" "platform" {
  provider   = databricks.workspace
  scope      = databricks_secret_scope.hunting.name
  principal  = local.platform_sp
  permission = "READ"

  depends_on = [databricks_mws_permission_assignment.users]
}
