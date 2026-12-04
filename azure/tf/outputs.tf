output "hub_network_subnets" {
  description = "Subnets created in the hub network"
  value       = var.create_hub ? module.hub[0].network_cidr_blocks : null
}

output "hub_resource_group_name" {
  description = "Name of created hub resource group"
  value       = var.create_hub ? azurerm_resource_group.hub[0].name : null
}

output "hub_workspace_info" {
  description = "URLs for the one (or more) deployed Databricks Workspaces"
  value       = var.create_hub ? [azurerm_resource_group.hub[0].name, length(module.serverless_workspace) > 0 ? module.serverless_workspace[0].workspace_url : null] : null
}

output "spoke_workspace_info" {
  description = "Information for the deployed spoke Databricks Workspace"
  value = {
    resource_group_name = module.spoke_workspace.resource_group_name
    workspace_url       = module.spoke_workspace.workspace_url
    workspace_id        = module.spoke_workspace.workspace_id
  }
}

output "spoke_workspace_catalog" {
  description = "Name of the catalog created for the spoke workspace"
  value       = module.spoke_catalog.catalog_name
}

output "spoke_workspace_network_cidr_blocks" {
  description = "CIDR blocks of the spoke workspace"
  value       = length(module.spoke_network) > 0 ? module.spoke_network[0].network_cidr_blocks : {}
}

output "spoke_network_policy_id" {
  description = "ID of the spoke network policy, if created"
  value       = length(databricks_account_network_policy.spoke) > 0 ? databricks_account_network_policy.spoke[0].network_policy_id : null
}

# Everything an add-on stack (for example azure/hunting) needs to build on the spoke workspace without reaching into
# SRA internals. Read it with a terraform_remote_state data source.
output "spoke_platform" {
  description = "Spoke workspace, network, governance and egress details for add-on stacks"
  value = {
    azure_environment     = var.azure_environment
    subscription_id       = var.subscription_id
    location              = var.location
    tags                  = module.spoke_workspace.tags
    databricks_account_id = var.databricks_account_id
    account_host          = local.databricks_account_host

    workspace_url       = module.spoke_workspace.workspace_url
    workspace_id        = module.spoke_workspace.workspace_id
    resource_group_name = module.spoke_workspace.resource_group_name
    resource_suffix     = module.spoke_workspace.resource_suffix
    metastore_id        = var.create_hub ? module.hub[0].metastore_id : var.databricks_metastore_id

    # For catalog storage accounts reached through private endpoints and the NCC
    ncc_id                = local.spoke_ncc_id
    ncc_name              = local.spoke_ncc_name
    dns_zone_ids          = module.spoke_workspace.dns_zone_ids
    privatelink_subnet_id = local.spoke_private_endpoint_subnet_id
    uc_storage_cmk        = local.uc_storage_cmk
    storage_soft_delete   = var.storage_soft_delete_retention_days
    storage_replication   = var.storage_replication_type

    # Diagnostic settings destination; null when SRA sends no diagnostics
    log_analytics_workspace_id = local.diagnostics_enabled ? local.log_analytics_workspace_id : null

    # Always null: the spoke is serverless-only, so no spoke traffic leaves through the firewall. Kept so add-ons that
    # read these keys still plan; their firewall rules are not created.
    firewall_policy_id = null
    egress_ip_group_id = null

    # Serverless egress. An add-on that owns the spoke's network policy (spoke_network_policy_override) copies these
    # so the spoke keeps SRA's allowlist and ingress rules. sra_managed is false when the spoke's base policy is
    # existing_network_policy_id, whose contents SRA does not know.
    serverless_egress = {
      sra_managed     = var.create_hub || var.create_spoke_network_policy
      sra_policy_id   = local.spoke_sra_network_policy_id
      bound_policy_id = local.spoke_network_policy_id
      allowed_domains = local.spoke_np_allowed_domains
      ingress         = local.network_policy_ingress
      ingress_dry_run = local.network_policy_ingress_dry_run
    }
  }
}
