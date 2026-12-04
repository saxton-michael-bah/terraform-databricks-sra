# Offline plan test: every provider is mocked and the SRA state is overridden, so nothing contacts Azure or Databricks.
# Run from azure/hunting/infra: terraform init && terraform test
mock_provider "azurerm" {
  mock_data "azurerm_client_config" {
    defaults = {
      tenant_id       = "00000000-0000-0000-0000-000000000000"
      object_id       = "00000000-0000-0000-0000-000000000000"
      subscription_id = "00000000-0000-0000-0000-000000000000"
    }
  }
}
mock_provider "azapi" {}
mock_provider "azuread" {}
mock_provider "databricks" {}
mock_provider "databricks" {
  alias = "account"
}
mock_provider "databricks" {
  alias = "workspace"
}

override_data {
  target = data.terraform_remote_state.sra
  values = {
    outputs = {
      spoke_platform = {
        account_host               = "https://accounts.azuredatabricks.net"
        azure_environment          = "public"
        databricks_account_id      = "00000000-0000-0000-0000-000000000000"
        subscription_id            = "00000000-0000-0000-0000-000000000000"
        location                   = "eastus2"
        resource_group_name        = "rg-spoke"
        resource_suffix            = "spoke"
        tags                       = {}
        workspace_id               = "1234567890"
        workspace_url              = "https://adb-1234567890.1.azuredatabricks.net"
        metastore_id               = "00000000-0000-0000-0000-000000000000"
        ncc_id                     = "ncc-id"
        ncc_name                   = "ncc"
        privatelink_subnet_id      = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-spoke/providers/Microsoft.Network/virtualNetworks/vnet/subnets/pl"
        dns_zone_ids               = { dfs = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.Network/privateDnsZones/privatelink.dfs.core.windows.net", blob = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.Network/privateDnsZones/privatelink.blob.core.windows.net" }
        uc_storage_cmk             = { enabled = false }
        storage_soft_delete        = 30
        storage_replication        = "ZRS"
        log_analytics_workspace_id = null
        firewall_policy_id         = null
        egress_ip_group_id         = null
        serverless_egress = {
          sra_managed     = true
          sra_policy_id   = "np-spoke"
          bound_policy_id = "np-spoke-hunt"
          allowed_domains = []
          ingress         = null
          ingress_dry_run = null
        }
      }
    }
  }
}

variables {
  resource_suffix       = "contosohunt01"
  alert_email_addresses = ["secops@example.com"]
  pods                  = { alpha = { description = "Pod Alpha" } }
  tenants = {
    contoso = {
      entra_tenant_id = "00000000-0000-0000-0000-000000000000"
      eventhub_fqdn   = "contoso-hunt.servicebus.windows.net"
      eventhub_name   = "defender-xdr"
      pod             = "alpha"
    }
  }
}

run "plan_test_hardening" {
  command = plan

  assert {
    condition     = databricks_restrict_workspace_admins_setting.this.restrict_workspace_admins[0].status == "RESTRICT_TOKENS_AND_JOB_RUN_AS"
    error_message = "Workspace admins should be restricted from minting tokens for, or running jobs as, the pipeline identity."
  }
  assert {
    condition     = databricks_account_setting_v2.personal_compute.personal_compute.value == "DELEGATE"
    error_message = "The Personal Compute policy should be delegated to workspaces, not on for every user."
  }
  assert {
    condition     = !anytrue([for g in databricks_grants.control.grant : contains(g.privileges, "READ_VOLUME")])
    error_message = "READ_VOLUME should be granted on the registry volume, not the whole control schema."
  }
  assert {
    condition     = anytrue([for g in databricks_grants.config_volume.grant : contains(g.privileges, "READ_VOLUME")])
    error_message = "The pipeline should be able to read the registry volume."
  }
}

run "plan_test_group_names_must_differ" {
  command = plan
  variables {
    admins_group_name = "hunt-fleet"
  }
  expect_failures = [databricks_group.fleet]
}

override_data {
  target = data.databricks_group.workspace_users
  values = {
    allow_cluster_create       = false
    allow_instance_pool_create = false
  }
}
