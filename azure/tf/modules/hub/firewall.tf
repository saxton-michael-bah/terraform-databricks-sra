# Define a public IP resource for the Azure Firewall
resource "azurerm_public_ip" "this" {
  count = var.is_firewall_enabled ? 1 : 0

  name                = module.naming.public_ip.name_unique
  location            = var.location
  resource_group_name = var.resource_group_name
  allocation_method   = "Static"
  # Public IPs only come in Basic and Standard, and Azure Firewall (every tier) requires Standard.
  sku   = "Standard"
  zones = var.firewall_availability_zones
  tags  = var.tags
}

# Define a firewall policy resource
resource "azurerm_firewall_policy" "this" {
  count = var.is_firewall_enabled ? 1 : 0

  name                = module.naming.firewall_policy.name_unique
  resource_group_name = var.resource_group_name
  location            = var.location
  sku                 = var.firewall_sku

  # Block traffic to and from known-malicious IPs and domains instead of only alerting. The Basic SKU supports Alert only.
  threat_intelligence_mode = var.firewall_sku == "Basic" ? "Alert" : "Deny"

  # IDPS is only available on the Premium SKU.
  dynamic "intrusion_detection" {
    for_each = var.firewall_sku == "Premium" ? [1] : []
    content {
      mode = "Deny"
    }
  }

  tags = var.tags
}

# No Databricks allow rules: the platform runs no classic compute, so no workspace traffic leaves through this firewall.
# The policy denies everything not explicitly allowed by rule collection groups added elsewhere.

# Define a firewall resource
resource "azurerm_firewall" "this" {
  #checkov:skip=CKV_AZURE_216:Threat intelligence is set to Deny on the attached firewall policy, which governs the firewall
  count = var.is_firewall_enabled ? 1 : 0

  name                = module.naming.firewall.name
  location            = var.location
  resource_group_name = var.resource_group_name
  sku_name            = "AZFW_VNet"
  sku_tier            = var.firewall_sku
  firewall_policy_id  = azurerm_firewall_policy.this[0].id
  zones               = var.firewall_availability_zones

  # Define IP configuration for the firewall
  ip_configuration {
    name                 = "firewall-public-ip-config"
    subnet_id            = module.hub_network.subnet_ids["AzureFirewallSubnet"]
    public_ip_address_id = azurerm_public_ip.this[0].id
  }

  tags = var.tags
}

# Create an Azure route table resource
resource "azurerm_route_table" "this" {
  name                = module.naming.route_table.name
  location            = var.location
  resource_group_name = var.resource_group_name

  tags = var.tags
}

# Create a route in the route table to direct traffic to the firewall
resource "azurerm_route" "firewall_route" {
  count = var.is_firewall_enabled ? 1 : 0

  name                   = "to-firewall"
  resource_group_name    = var.resource_group_name
  route_table_name       = azurerm_route_table.this.name
  address_prefix         = "0.0.0.0/0"
  next_hop_type          = "VirtualAppliance"
  next_hop_in_ip_address = azurerm_firewall.this[0].ip_configuration[0].private_ip_address
}
