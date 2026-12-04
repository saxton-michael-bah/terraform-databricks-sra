# Create workspace subnets
resource "azurerm_subnet" "workspace_subnets" {
  for_each = local.workspace_subnets

  name                 = "${module.naming.subnet.name}-${each.key}"
  resource_group_name  = azurerm_virtual_network.this.resource_group_name
  virtual_network_name = azurerm_virtual_network.this.name

  address_prefixes = [module.subnet_addrs.network_cidr_blocks[each.key]]

  # Storage traffic takes the service endpoint (it overrides the route to the firewall) and the policy limits it to the
  # allowed accounts. See storage_service_endpoint_policy below.
  service_endpoint_policy_ids = var.storage_service_endpoint_policy.enabled ? [azurerm_subnet_service_endpoint_storage_policy.this[0].id] : null

  dynamic "service_endpoint" {
    for_each = var.storage_service_endpoint_policy.enabled ? [1] : []
    content {
      service = var.storage_service_endpoint_policy.global ? "Microsoft.Storage.Global" : "Microsoft.Storage"
    }
  }

  delegation {
    name = "databricks-container-subnet-delegation"

    service_delegation {
      name = "Microsoft.Databricks/workspaces"
      actions = [
        "Microsoft.Network/virtualNetworks/subnets/join/action",
        "Microsoft.Network/virtualNetworks/subnets/prepareNetworkPolicies/action",
        "Microsoft.Network/virtualNetworks/subnets/unprepareNetworkPolicies/action",
      ]
    }
  }
}

# Classic compute may only reach Azure Databricks managed storage and the listed accounts; storage reached through private
# endpoints is unaffected. https://learn.microsoft.com/azure/databricks/security/network/classic/service-endpoints
resource "azurerm_subnet_service_endpoint_storage_policy" "this" {
  count = var.storage_service_endpoint_policy.enabled ? 1 : 0

  name                = "${module.naming.virtual_network.name}-sep"
  resource_group_name = azurerm_virtual_network.this.resource_group_name
  location            = var.location

  definition {
    name              = "databricks-managed-storage"
    description       = "Azure Databricks managed storage (artifacts, logs, system tables)"
    service           = "Global"
    service_resources = ["/services/Azure/Databricks"]
  }

  dynamic "definition" {
    for_each = length(var.storage_service_endpoint_policy.storage_account_ids) > 0 ? [1] : []
    content {
      name              = "allowed-storage-accounts"
      description       = "Customer storage accounts classic compute may reach"
      service           = "Microsoft.Storage"
      service_resources = var.storage_service_endpoint_policy.storage_account_ids
    }
  }

  tags = var.tags
}

resource "azurerm_subnet_network_security_group_association" "workspace_subnets" {
  for_each = azurerm_subnet.workspace_subnets

  subnet_id                 = each.value.id
  network_security_group_id = azurerm_network_security_group.this.id
}

# Associate the route table with the host subnet
resource "azurerm_subnet_route_table_association" "workspace_subnets" {
  for_each = azurerm_subnet.workspace_subnets

  subnet_id      = each.value.id
  route_table_id = var.route_table_id
}

resource "azurerm_ip_group_cidr" "workspace_subnet_host" {
  count = var.workspace_subnets.add_to_ip_group ? 1 : 0

  ip_group_id = var.ipgroup_id
  cidr        = azurerm_subnet.workspace_subnets["host"].address_prefixes[0]
}

resource "azurerm_ip_group_cidr" "workspace_subnet_container" {
  count = var.workspace_subnets.add_to_ip_group ? 1 : 0

  ip_group_id = var.ipgroup_id
  cidr        = azurerm_subnet.workspace_subnets["container"].address_prefixes[0]
}

# Create the privatelink subnet
resource "azurerm_subnet" "privatelink" {
  name                 = "${module.naming.subnet.name}-pl"
  resource_group_name  = azurerm_virtual_network.this.resource_group_name
  virtual_network_name = azurerm_virtual_network.this.name

  address_prefixes = [module.subnet_addrs.network_cidr_blocks["privatelink"]]
}

# Create any extra subnets
resource "azurerm_subnet" "extra" {
  #checkov:skip=CKV2_AZURE_31:Extra subnets host Azure-managed services such as AzureFirewallSubnet, which does not allow an NSG
  for_each = var.extra_subnets

  name                 = each.value.name
  resource_group_name  = azurerm_virtual_network.this.resource_group_name
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = [module.subnet_addrs.network_cidr_blocks[each.value.name]]
}
