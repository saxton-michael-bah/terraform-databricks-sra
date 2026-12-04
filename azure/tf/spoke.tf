locals {
  resource_group_name = var.create_workspace_resource_group ? azurerm_resource_group.spoke[0].name : var.existing_resource_group_name
}

resource "azurerm_resource_group" "spoke" {
  count = var.create_workspace_resource_group ? 1 : 0

  location = var.location
  name     = "rg-${var.resource_suffix}"
  tags     = var.tags
}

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
  route_table_id           = var.create_hub ? module.hub[0].route_table_id : var.existing_hub_vnet.route_table_id
  ipgroup_id               = var.create_hub ? module.hub[0].ipgroup_id : (var.create_spoke_firewall_rules ? azurerm_ip_group.spoke[0].id : null)
  virtual_network_peerings = var.create_hub ? { hub = { remote_virtual_network_id = module.hub[0].vnet_id } } : { hub = { remote_virtual_network_id = var.existing_hub_vnet.vnet_id } }
  encryption_enabled       = var.workspace_vnet.encryption_enabled || try(var.workspace_security_compliance.compliance_security_profile_enabled, false) == true
  private_dns_zone_names = {
    backend = local.private_dns_zone_names.backend
    dfs     = local.private_dns_zone_names.dfs
    blob    = local.private_dns_zone_names.blob
  }
  workspace_subnets = {
    new_bits        = var.workspace_vnet.new_bits
    add_to_ip_group = var.create_hub || var.create_spoke_firewall_rules
  }
  storage_service_endpoint_policy = {
    enabled             = local.storage_service_endpoint_policy
    global              = var.classic_storage_access.global_service_endpoint
    storage_account_ids = var.classic_storage_access.allowed_storage_account_ids
  }
}

module "spoke_workspace" {
  source = "./modules/workspace"

  # Azure/Network parameters
  location                     = var.location
  resource_suffix              = var.resource_suffix
  resource_group_name          = local.resource_group_name
  tags                         = var.tags
  enhanced_security_compliance = var.workspace_security_compliance
  name_overrides               = var.workspace_name_overrides
  network_configuration        = var.create_workspace_vnet ? module.spoke_network[0].network_configuration : var.existing_workspace_vnet.network_configuration
  dns_zone_ids                 = var.create_workspace_vnet ? module.spoke_network[0].dns_zone_ids : var.existing_workspace_vnet.dns_zone_ids

  # KMS parameters
  is_kms_enabled          = var.cmk_enabled
  managed_disk_key_id     = local.cmk_managed_disk_key_id
  managed_services_key_id = local.cmk_managed_services_key_id
  key_vault_id            = local.cmk_keyvault_id

  # Account parameters
  ncc_id                   = var.create_hub ? module.hub[0].ncc_id : var.existing_ncc_id
  ncc_name                 = var.create_hub ? module.hub[0].ncc_name : var.existing_ncc_name
  network_policy_id        = var.create_hub ? module.hub[0].network_policy_id : (var.create_spoke_network_policy ? databricks_account_network_policy.spoke[0].network_policy_id : var.existing_network_policy_id)
  metastore_id             = var.create_hub ? module.hub[0].metastore_id : var.databricks_metastore_id
  provisioner_principal_id = data.azurerm_client_config.current.object_id
}

# Runs against the workspace-scoped provider (host = workspace_url, which carries the correct .usgov
# segment on Evergreen) rather than provider_config { workspace_id }, whose SDK-side host derivation
# hardcodes .databricks.azure.us and fails DNS resolution in Azure US Gov.
resource "databricks_disable_legacy_access_setting" "spoke" {
  provider = databricks.spoke_workspace

  # Legacy access off means no workspace Hive metastore, so the firewall needs no Sql rule (local.classic_egress).
  disable_legacy_access {
    value = !var.legacy_hive_metastore_access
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
  subnet_id           = module.spoke_workspace.subnet_ids.privatelink
  tags                = module.spoke_workspace.tags

  # Account parameters
  metastore_id = var.create_hub ? module.hub[0].metastore_id : var.databricks_metastore_id
  ncc_id       = module.spoke_workspace.ncc_id
  ncc_name     = module.spoke_workspace.ncc_name

  cmk                              = local.uc_storage_cmk
  soft_delete_retention_days       = var.storage_soft_delete_retention_days
  storage_account_replication_type = var.storage_replication_type

  force_destroy = var.catalog_force_destroy
}
# ---------------
# Firewall rules
# ---------------
# Creates firewall rules for spoke workspaces when using a BYO hub with an existing firewall.
# This is only used when create_hub = false and create_spoke_firewall_rules = true.

resource "azurerm_ip_group" "spoke" {
  count = var.create_spoke_firewall_rules ? 1 : 0

  name                = "${var.resource_suffix}-adb-subnets"
  resource_group_name = local.resource_group_name
  location            = var.location
  tags                = var.tags

  lifecycle {
    ignore_changes = [cidrs]
  }
}

# Regional service tags for the spoke network rules (same pattern as modules/hub/firewall.tf)
data "azurerm_network_service_tags" "spoke" {
  for_each = var.create_spoke_firewall_rules ? toset(["Sql", "Storage", "EventHub"]) : toset([])

  location        = var.location
  service         = each.key
  location_filter = var.location
}

locals {
  # Service tags scoped to the deployment region (same pattern as modules/hub/locals.tf)
  spoke_fw_service_tags = { for service, tag in data.azurerm_network_service_tags.spoke : lower(service) => tag.name }

  spoke_fw_data_service_rules = [
    for rule in [
      local.classic_egress.storage_service_tag ? { name = "adb-storage", tag = lookup(local.spoke_fw_service_tags, "storage", "Storage"), port = "443" } : null,
      local.classic_egress.sql_service_tag ? { name = "adb-sql", tag = lookup(local.spoke_fw_service_tags, "sql", "Sql"), port = "3306" } : null,
      length(local.classic_egress.eventhub_fqdns) == 0 ? { name = "adb-eventhub", tag = lookup(local.spoke_fw_service_tags, "eventhub", "EventHub"), port = "9093" } : null,
    ] : rule if rule != null
  ]

  # Application rules (same pattern as modules/hub/firewall.tf)
  spoke_fw_application_rules = var.create_spoke_firewall_rules ? [
    for rule in [
      {
        name              = "IPinfo"
        source_ip_groups  = [azurerm_ip_group.spoke[0].id]
        destination_fqdns = ["*.ipinfo.io", "ipinfo.io"]
        protocols = toset([
          { port = "443", type = "Https" },
          { port = "8080", type = "Http" },
          { port = "80", type = "Http" }
        ])
      },
      {
        name              = "ganglia"
        source_ip_groups  = [azurerm_ip_group.spoke[0].id]
        destination_fqdns = ["cdnjs.cloudflare.com"]
        protocols = toset([
          { port = "443", type = "Https" }
        ])
      },
      length(local.classic_egress.eventhub_fqdns) > 0 ? {
        name              = "adb-eventhub"
        source_ip_groups  = [azurerm_ip_group.spoke[0].id]
        destination_fqdns = local.classic_egress.eventhub_fqdns
        protocols = toset([
          { port = "9093", type = "Https" }
        ])
      } : null,
      length(var.allowed_fqdns) > 0 ? {
        name              = "public-repos"
        source_ip_groups  = [azurerm_ip_group.spoke[0].id]
        destination_fqdns = var.allowed_fqdns
        protocols = toset([
          { port = "443", type = "Https" }
        ])
      } : null
    ] : rule if rule != null
  ] : []
}

resource "azurerm_firewall_policy_rule_collection_group" "spoke" {
  count = var.create_spoke_firewall_rules ? 1 : 0

  name               = "${var.resource_suffix}-databricks-spoke"
  firewall_policy_id = var.existing_firewall_policy_id
  priority           = 300

  # Same narrowing as the hub firewall (modules/hub/firewall.tf): only the data-service fallbacks are network rules.
  dynamic "network_rule_collection" {
    for_each = length(local.spoke_fw_data_service_rules) > 0 ? [1] : []
    content {
      name     = "${var.resource_suffix}-databricks-network-rc"
      priority = 100
      action   = "Allow"

      dynamic "rule" {
        for_each = local.spoke_fw_data_service_rules
        content {
          name                  = rule.value.name
          protocols             = ["TCP"]
          source_ip_groups      = [azurerm_ip_group.spoke[0].id]
          destination_addresses = [rule.value.tag]
          destination_ports     = [rule.value.port]
        }
      }
    }
  }

  application_rule_collection {
    name     = "${var.resource_suffix}-databricks-app-rc"
    priority = 101
    action   = "Allow"

    dynamic "rule" {
      for_each = local.spoke_fw_application_rules
      content {
        name              = rule.value.name
        source_ip_groups  = rule.value.source_ip_groups
        destination_fqdns = rule.value.destination_fqdns
        dynamic "protocols" {
          for_each = rule.value.protocols
          content {
            port = protocols.value.port
            type = protocols.value.type
          }
        }
      }
    }
  }
}

# ---------------
# Network Policy
# ---------------
# Creates a network policy for spoke serverless compute when using a BYO hub.
# This is only used when create_hub = false and create_spoke_network_policy = true.

locals {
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
  spoke_backend_dns_zone_id = var.create_workspace_vnet ? module.spoke_network[0].dns_zone_ids.backend : var.existing_workspace_vnet.dns_zone_ids.backend
}

resource "azurerm_private_dns_a_record" "spoke_service_direct" {
  count = var.create_service_direct_private_endpoint ? 1 : 0

  name                = module.hub[0].service_direct.dns_record_name
  private_dns_zone_id = local.spoke_backend_dns_zone_id
  ttl                 = 300
  records             = [module.hub[0].service_direct.private_ip_address]

  tags = var.tags
}
