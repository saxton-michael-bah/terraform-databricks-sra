# Managed hunting platform. Apply the SRA stack (azure/tf) first; this stack reads its spoke_platform output.

# Where the SRA state lives. For a remote backend, use the same arguments as a terraform_remote_state data source:
# sra_state = {
#   backend = "azurerm"
#   config = {
#     resource_group_name  = "rg-tfstate"
#     storage_account_name = "sttfstate"
#     container_name       = "tfstate"
#     key                  = "sra.tfstate"
#     use_azuread_auth     = "true"
#   }
# }

# Must make the hunting storage account name globally unique.
resource_suffix = "contosohunt01"

pods = {
  alpha = { description = "Pod Alpha: financial services customers" }
  bravo = { description = "Pod Bravo: healthcare customers" }
}

# One entry per customer. The key is the tenant_id stamped on that customer's rows.
tenants = {
  contoso = {
    entra_tenant_id = "00000000-0000-0000-0000-000000000000"
    eventhub_fqdn   = "contoso-hunt.servicebus.windows.net"
    eventhub_name   = "defender-xdr"
    pod             = "alpha"
  }
  # fabrikam = {
  #   entra_tenant_id = "11111111-1111-1111-1111-111111111111"
  #   eventhub_fqdn   = "fabrikam-hunt.servicebus.windows.net"
  #   eventhub_name   = "defender-xdr"
  #   consumer_group  = "databricks-hunt"
  #   pod             = "bravo"
  #   enabled         = false   # offboarding: stops ingestion and egress, keeps data until deleted
  # }
}

# Pipeline tables analysts may read. Anything the pipeline writes that is not listed here stays invisible to analysts.
analyst_views = {
  device_process_events = { source = "silver.device_process_events" }
  device_network_events = { source = "silver.device_network_events" }
  alerts                = { source = "detections.alerts" }
  indicators            = { source = "intel.indicators", tenant_scoped = false }
}

alert_email_addresses = ["hunt-platform@example.com"]
