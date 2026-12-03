terraform {
  required_providers {
    databricks = {
      source                = "databricks/databricks"
      version               = ">=1.113.0"
      configuration_aliases = [databricks.workspace]
    }
    azurerm = {
      source  = "hashicorp/azurerm"
      version = ">=5.5.0"
    }
    time = {
      source  = "hashicorp/time"
      version = ">=0.13"
    }
  }
  required_version = ">=1.0"
}
