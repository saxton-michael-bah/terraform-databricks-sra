# Define subnets using cidrsubnet function
locals {
  # No Databricks-delegated (classic compute) subnets: every workspace on this platform is serverless-only.
  subnets = concat(
    var.private_link_subnet.create ? [
      {
        name     = "privatelink"
        new_bits = var.private_link_subnet.new_bits
      }
    ] : [],
    values(var.extra_subnets)
  )
}

module "subnet_addrs" {
  source  = "hashicorp/subnets/cidr"
  version = "~>1.0"

  base_cidr_block = var.vnet_cidr
  networks        = local.subnets
}

module "naming" {
  source  = "Azure/naming/azurerm"
  version = "~>0.4"
  suffix  = [var.resource_suffix]
}

# Create a virtual network
resource "azurerm_virtual_network" "this" {
  name                = module.naming.virtual_network.name
  location            = var.location
  resource_group_name = var.resource_group_name
  address_space       = [var.vnet_cidr]

  dynamic "encryption" {
    for_each = var.encryption_enabled ? [1] : []
    content {
      enforcement = "AllowUnencrypted"
    }
  }

  tags = var.tags
}

# Create a network security group
resource "azurerm_network_security_group" "this" {
  name                = module.naming.network_security_group.name
  location            = var.location
  resource_group_name = var.resource_group_name

  tags = var.tags
}

