locals {
  resource_group_name = var.create_workspace_resource_group ? azurerm_resource_group.spoke[0].name : var.existing_resource_group_name
}

resource "azurerm_resource_group" "spoke" {
  count = var.create_workspace_resource_group ? 1 : 0

  location = var.location
  name     = "rg-${var.resource_suffix}"
  tags     = var.tags
}

# The spoke VNet holds private endpoints only (the workspace's browser authentication endpoint and Unity Catalog
# storage). It has no Databricks-delegated subnets: the spoke workspace is serverless-only, so no compute runs in it.
module "spoke_network" {
  source = "./modules/virtual_network"
  count  = var.workspace_vnet != null ? 1 : 0

  # Azure Parameters
  resource_suffix     = var.resource_suffix
  tags                = var.tags
  resource_group_name = local.resource_group_name
  location            = var.location

  # Networking Parameters
  vnet_cidr                = var.workspace_vnet.cidr
  virtual_network_peerings = var.create_hub ? { hub = { remote_virtual_network_id = module.hub[0].vnet_id } } : { hub = { remote_virtual_network_id = var.existing_hub_vnet.vnet_id } }
  encryption_enabled       = var.workspace_vnet.encryption_enabled || try(var.workspace_security_compliance.compliance_security_profile_enabled, false) == true
  private_dns_zone_names = {
    backend = local.private_dns_zone_names.backend
    dfs     = local.private_dns_zone_names.dfs
    blob    = local.private_dns_zone_names.blob
  }
}

locals {
  spoke_private_endpoint_subnet_id = var.create_workspace_vnet ? module.spoke_network[0].network_configuration.private_endpoint_subnet_id : var.existing_workspace_vnet.network_configuration.private_endpoint_subnet_id
  spoke_dns_zone_ids               = var.create_workspace_vnet ? module.spoke_network[0].dns_zone_ids : var.existing_workspace_vnet.dns_zone_ids
  spoke_ncc_id                     = var.create_hub ? module.hub[0].ncc_id : var.existing_ncc_id
  spoke_ncc_name                   = var.create_hub ? module.hub[0].ncc_name : var.existing_ncc_name
}

# The platform never runs classic compute. computeMode = "Serverless" makes Azure reject cluster and pool creation in
# this workspace, whatever entitlements or policies say.
module "spoke_workspace" {
  source = "./modules/serverless_workspace"

  # Azure/Network parameters
  location                     = var.location
  resource_suffix              = var.resource_suffix
  resource_group_name          = local.resource_group_name
  tags                         = var.tags
  enhanced_security_compliance = var.workspace_security_compliance
  name_overrides               = var.workspace_name_overrides
  private_endpoint_subnet_id   = local.spoke_private_endpoint_subnet_id
  dns_zone_ids                 = local.spoke_dns_zone_ids

  # KMS parameters. A serverless workspace has no managed disks or DBFS root, so only the managed services key applies.
  is_kms_enabled          = var.cmk_enabled
  managed_services_key_id = local.cmk_managed_services_key_id

  # Account parameters
  ncc_id                   = local.spoke_ncc_id
  network_policy_id        = local.spoke_network_policy_id
  metastore_id             = var.create_hub ? module.hub[0].metastore_id : var.databricks_metastore_id
  provisioner_principal_id = data.azurerm_client_config.current.object_id
}

# Serverless workspaces need Default Storage, which Azure Government regions do not offer yet (see module
# "serverless_workspace" in main.tf). There is no classic fallback, so a Government deployment stops here.
resource "terraform_data" "serverless_only" {
  lifecycle {
    precondition {
      condition     = var.azure_environment != "usgovernment"
      error_message = "The spoke workspace is serverless-only and Azure Government does not support serverless workspaces (Default Storage) yet. SRA does not deploy classic compute."
    }
  }
}

# Runs against the workspace-scoped provider (host = workspace_url, which carries the correct .usgov
# segment on Evergreen) rather than provider_config { workspace_id }, whose SDK-side host derivation
# hardcodes .databricks.azure.us and fails DNS resolution in Azure US Gov.
resource "databricks_disable_legacy_access_setting" "spoke" {
  provider = databricks.spoke_workspace

  disable_legacy_access {
    value = true
  }

  depends_on = [module.spoke_workspace]
}


module "spoke_catalog" {
  source = "./modules/catalog"

  providers = {
    databricks.workspace = databricks.spoke_workspace
  }

  catalog_name         = module.spoke_workspace.resource_suffix
  is_default_namespace = true

  # Azure/Network parameters
  dns_zone_ids        = module.spoke_workspace.dns_zone_ids
  location            = var.location
  resource_group_name = module.spoke_workspace.resource_group_name
  resource_suffix     = module.spoke_workspace.resource_suffix
  subnet_id           = local.spoke_private_endpoint_subnet_id
  tags                = module.spoke_workspace.tags

  # Account parameters
  metastore_id = var.create_hub ? module.hub[0].metastore_id : var.databricks_metastore_id
  ncc_id       = local.spoke_ncc_id
  ncc_name     = local.spoke_ncc_name

  cmk                              = local.uc_storage_cmk
  soft_delete_retention_days       = var.storage_soft_delete_retention_days
  storage_account_replication_type = var.storage_replication_type

  force_destroy = var.catalog_force_destroy
}
# ---------------
# Network Policy
# ---------------
# Creates a network policy for spoke serverless compute when using a BYO hub.
# This is only used when create_hub = false and create_spoke_network_policy = true.

locals {
  # The policy SRA would bind the spoke to, and the one it is bound to (an add-on stack's policy when overridden).
  spoke_sra_network_policy_id = var.create_hub ? module.hub[0].network_policy_id : (var.create_spoke_network_policy ? databricks_account_network_policy.spoke[0].network_policy_id : var.existing_network_policy_id)
  spoke_network_policy_id     = var.spoke_network_policy_override != null ? var.spoke_network_policy_override : local.spoke_sra_network_policy_id

  spoke_np_allowed_domains = [for dest in var.allowed_fqdns : dest if !startswith(dest, "*.")]
  spoke_np_allowed_destinations = [
    for dest in local.spoke_np_allowed_domains :
    {
      destination               = dest
      internet_destination_type = "DNS_NAME"
    }
  ]
}

resource "databricks_account_network_policy" "spoke" {
  count = var.create_spoke_network_policy ? 1 : 0

  network_policy_id = "np-${var.resource_suffix}-restrictive"
  account_id        = var.databricks_account_id
  egress = {
    network_access = {
      restriction_mode              = "RESTRICTED_ACCESS"
      allowed_internet_destinations = local.spoke_np_allowed_destinations
      policy_enforcement = {
        enforcement_mode = "ENFORCED"
      }
    }
  }
  ingress         = local.network_policy_ingress
  ingress_dry_run = local.network_policy_ingress_dry_run
}

# Publish the hub's Service Direct private endpoint in the spoke's privatelink.azuredatabricks.net zone so that spoke
# compute resolves <region>.service-direct to the hub private endpoint over VNet peering. For a BYO spoke network, the
# record is added to the zone in existing_workspace_vnet.dns_zone_ids.backend.
locals {
  spoke_backend_dns_zone_id = local.spoke_dns_zone_ids.backend
}

resource "azurerm_private_dns_a_record" "spoke_service_direct" {
  count = var.create_service_direct_private_endpoint ? 1 : 0

  name                = module.hub[0].service_direct.dns_record_name
  private_dns_zone_id = local.spoke_backend_dns_zone_id
  ttl                 = 300
  records             = [module.hub[0].service_direct.private_ip_address]

  tags = var.tags
}
