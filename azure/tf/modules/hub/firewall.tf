locals {
  data_service_network_rules = [
    for rule in [
      var.classic_egress.storage_service_tag ? { name = "adb-storage", tag = lookup(local.service_tags, "storage", "Storage"), port = "443" } : null,
      var.classic_egress.sql_service_tag ? { name = "adb-sql", tag = lookup(local.service_tags, "sql", "Sql"), port = "3306" } : null,
      length(var.classic_egress.eventhub_fqdns) == 0 ? { name = "adb-eventhub", tag = lookup(local.service_tags, "eventhub", "EventHub"), port = "9093" } : null,
    ] : rule if rule != null
  ]

  firewall_application_rules = [
    for rule in [
      {
        name              = "IPinfo"
        source_ip_groups  = [azurerm_ip_group.this.id]
        destination_fqdns = ["*.ipinfo.io", "ipinfo.io"]
        protocols = toset([
          {
            port = "443",
            type = "Https"
          },
          {
            port = "8080",
            type = "Http"
          },
          {
            port = "80",
            type = "Http"
          }
        ])
      },
      {
        name              = "ganglia"
        source_ip_groups  = [azurerm_ip_group.this.id]
        destination_fqdns = ["cdnjs.cloudflare.com"]
        protocols = toset([
          {
            port = "443",
            type = "Https"
          }
        ])
      },
      # Kafka over TLS to the Databricks observability Event Hubs; matched on the TLS SNI, so only these hosts pass.
      length(var.classic_egress.eventhub_fqdns) > 0 ? {
        name              = "adb-eventhub"
        source_ip_groups  = [azurerm_ip_group.this.id]
        destination_fqdns = var.classic_egress.eventhub_fqdns
        protocols = toset([
          {
            port = "9093",
            type = "Https"
          }
        ])
      } : null,
      length(var.public_repos) > 0 ? {
        name              = "public-repos"
        source_ip_groups  = [azurerm_ip_group.this.id]
        destination_fqdns = var.public_repos
        protocols = toset([
          {
            port = "443",
            type = "Https"
          }
        ])
      } : null
    ] : rule if rule != null
  ]
}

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

# Look up the regional service tags used by the network rules below. The tag names come from Azure's service tags API
# rather than being constructed from var.location, so they are correct in every cloud and region. The plan fails if a
# tag does not exist in the region.
data "azurerm_network_service_tags" "this" {
  for_each = var.is_firewall_enabled ? toset(["Sql", "Storage", "EventHub"]) : toset([])

  location        = var.location
  service         = each.key
  location_filter = var.location
}

# Define a firewall policy rule collection group resource
resource "azurerm_firewall_policy_rule_collection_group" "this" {
  count = var.is_firewall_enabled ? 1 : 0

  name               = "${var.resource_suffix}-databricks"
  firewall_policy_id = azurerm_firewall_policy.this[0].id
  priority           = 200

  # Network rules for Azure data services, each to the narrowest destination that works (see var.classic_egress).
  # Storage normally goes through the spoke subnets' service endpoint policy and Event Hubs through the FQDN application
  # rule below, so this collection is only present for the fallbacks.
  dynamic "network_rule_collection" {
    for_each = length(local.data_service_network_rules) > 0 ? [1] : []
    content {
      name     = "${var.resource_suffix}-databricks-network-rc"
      priority = 100
      action   = "Allow"

      dynamic "rule" {
        for_each = local.data_service_network_rules
        content {
          name                  = rule.value.name
          protocols             = ["TCP"]
          source_ip_groups      = [azurerm_ip_group.this.id]
          destination_addresses = [rule.value.tag]
          destination_ports     = [rule.value.port]
        }
      }
    }
  }

  # Define application rule collection within the rule collection group
  application_rule_collection {
    name     = "${var.resource_suffix}-databricks-app-rc"
    priority = 101
    action   = "Allow"

    # Define rules within the application rule collection
    dynamic "rule" {
      for_each = local.firewall_application_rules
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

  depends_on = [
    azurerm_firewall_policy_rule_collection_group.this
  ]
}

resource "azurerm_ip_group" "this" {
  name                = "${var.resource_suffix}-adb-subnets"
  resource_group_name = var.resource_group_name
  location            = var.location
  tags                = var.tags

  lifecycle {
    ignore_changes = [cidrs]
  }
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
