# The SRA stack (azure/tf) owns the platform. This stack reads its spoke_platform output and adds the managed hunting
# product on top of the spoke workspace, with its own state.
data "terraform_remote_state" "sra" {
  backend = var.sra_state.backend
  config  = var.sra_state.config
}

locals {
  platform = data.terraform_remote_state.sra.outputs.spoke_platform
}

provider "azurerm" {
  features {}
  storage_use_azuread = true
  environment         = local.platform.azure_environment
  subscription_id     = local.platform.subscription_id
}

# The SRA catalog module approves its storage private endpoints through azapi.
provider "azapi" {
  environment     = local.platform.azure_environment
  subscription_id = local.platform.subscription_id
}

provider "azuread" {
  environment = local.platform.azure_environment
}

# Account-level provider. Unaliased as well as aliased because the SRA catalog module creates NCC private endpoint
# rules with the default databricks provider.
provider "databricks" {
  host              = local.platform.account_host
  account_id        = local.platform.databricks_account_id
  azure_environment = local.platform.azure_environment
}

provider "databricks" {
  alias             = "account"
  host              = local.platform.account_host
  account_id        = local.platform.databricks_account_id
  azure_environment = local.platform.azure_environment
}

# Workspace URL as an explicit host, for the same Azure Government reason as in the SRA providers.tf.
provider "databricks" {
  alias             = "workspace"
  host              = local.platform.workspace_url
  azure_environment = local.platform.azure_environment
}

provider "time" {}
