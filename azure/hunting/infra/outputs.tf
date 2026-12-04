output "catalog_name" {
  description = "Hunting catalog"
  value       = module.hunt_catalog.catalog_name
}

output "ingest_app_client_id" {
  description = "Client ID of the multi-tenant ingestion app. Customers create its service principal in their tenant during onboarding."
  value       = azuread_application.ingest.client_id
}

output "analyst_warehouse_id" {
  description = "Serverless SQL warehouse analysts query the analyst schema with"
  value       = databricks_sql_endpoint.hunt.id
}

output "network_policy_id" {
  description = "Serverless network policy for the spoke. Set spoke_network_policy_override to this in the SRA tfvars."
  value       = databricks_account_network_policy.hunt.network_policy_id
}

output "pipeline_bundle_inputs" {
  description = "What the pipeline bundle needs: where to write, the registry to build tenant flows from, and the identity to run as"
  value = {
    catalog            = module.hunt_catalog.catalog_name
    writable_schemas   = local.pipeline_schemas
    registry_path      = databricks_file.registry.path
    run_as_sp_app_id   = databricks_service_principal.platform.application_id
    secret_scope       = databricks_secret_scope.hunting.name
    client_secret_key  = databricks_secret.ingest_client_secret.key
    egress_allowed_for = keys(local.enabled_tenants)
    compute            = "serverless"
  }
}
