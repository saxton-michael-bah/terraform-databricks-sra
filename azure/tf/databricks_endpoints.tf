# Azure Databricks observability Event Hubs endpoints that classic compute must reach on TCP 9093, by workspace region.
# Source: "Metastore, artifact Blob storage, system tables storage, log Blob storage, and Event Hubs endpoint domain
# names" in https://learn.microsoft.com/azure/databricks/resources/ip-domain-region (retrieved 2026-12-04). Allowing these
# names, instead of the regional EventHub service tag, stops classic compute reaching other Event Hubs namespaces.
# Regions missing here fall back to the service tag; add them when Databricks publishes them.
locals {
  databricks_eventhub_endpoints = {
    australiacentral   = ["prod-australiaeast-observabilityeventhubs.servicebus.windows.net"]
    australiacentral2  = ["prod-australiaeast-observabilityeventhubs.servicebus.windows.net"]
    australiaeast      = ["prod-australiaeast-observabilityeventhubs.servicebus.windows.net"]
    australiasoutheast = ["prod-austsec2-observabilityeventhubs.servicebus.windows.net", "prod-australiaeast-observabilityeventhubs.servicebus.windows.net"]
    brazilsouth        = ["prod-brazilsouth-observabilityeventhubs.servicebus.windows.net"]
    canadacentral      = ["prod-canadacentral-observabilityeventhubs.servicebus.windows.net"]
    canadaeast         = ["prod-canadaeastc2-observabilityeventhubs.servicebus.windows.net", "prod-canadacentral-observabilityeventhubs.servicebus.windows.net"]
    centralindia       = ["prod-centralindia-observabilityeventhubs.servicebus.windows.net"]
    centralus          = ["prod-westus-observabilityeventhubs.servicebus.windows.net", "prod-centralusc2-observabilityeventhubs.servicebus.windows.net"]
    chinaeast2         = ["prod-chinaeast2-observabilityeventhubs.servicebus.chinacloudapi.cn"]
    chinaeast3         = ["prod-chinaeast2-observabilityeventhubs.servicebus.chinacloudapi.cn"]
    chinanorth2        = ["prod-chinanorth2-observabilityeventhubs.servicebus.chinacloudapi.cn"]
    chinanorth3        = ["prod-chinanorth2-observabilityeventhubs.servicebus.chinacloudapi.cn", "prod-chinanorth3c2-observabilityeventhubs.servicebus.chinacloudapi.cn"]
    eastasia           = ["prod-eastasiac2-observabilityeventhubs.servicebus.windows.net", "prod-southeastasia-observabilityeventhubs.servicebus.windows.net"]
    eastus             = ["prod-eastus1-observabilityeventhubs.servicebus.windows.net", "prod-eastusc2-observabilityeventhubs.servicebus.windows.net", "prod-eastusc3-observabilityeventhubs.servicebus.windows.net"]
    eastus2            = ["prod-eastus2-observabilityeventhubs.servicebus.windows.net", "prod-eastus2c2-observabilityeventhubs.servicebus.windows.net", "prod-eastus2c3-observabilityeventhubs.servicebus.windows.net"]
    francecentral      = ["prod-francecentral-observabilityeventhubs.servicebus.windows.net"]
    germanywestcentral = ["prod-germanywestcentral-observabilityeventhubs.servicebus.windows.net"]
    japaneast          = ["prod-japaneast-observabilityeventhubs.servicebus.windows.net"]
    japanwest          = ["prod-japaneast-observabilityeventhubs.servicebus.windows.net"]
    jioindiawest       = ["prod-jioindiawest-observabilityeventhubs.servicebus.windows.net"]
    koreacentral       = ["prod-koreacentral-observabilityeventhubs.servicebus.windows.net"]
    mexicocentral      = ["prod-mexicocentral-observabilityeventhubs.servicebus.windows.net"]
    northcentralus     = ["prod-westus-observabilityeventhubs.servicebus.windows.net", "prod-northcentralusc2-observabilityeventhubs.servicebus.windows.net"]
    northeurope        = ["prod-westeurope-observabilityeventhubs.servicebus.windows.net", "prod-northeuropec2-observabilityeventhubs.servicebus.windows.net"]
    norwayeast         = ["prod-norwayeast-observabilityeventhubs.servicebus.windows.net"]
    qatarcentral       = ["prod-qatarcentral-observabilityeventhubs.servicebus.windows.net"]
    southafricanorth   = ["prod-southafricanorth-observabilityeventhubs.servicebus.windows.net"]
    southcentralus     = ["prod-southcentralusc3-observabilityeventhubs.servicebus.windows.net", "prod-westus-observabilityeventhubs.servicebus.windows.net", "prod-southcentralusc2-observabilityeventhubs.servicebus.windows.net"]
    southeastasia      = ["prod-southeastasia-observabilityeventhubs.servicebus.windows.net"]
    southindia         = ["prod-centralindia-observabilityeventhubs.servicebus.windows.net"]
    swedencentral      = ["prod-swedencentral-observabilityeventhubs.servicebus.windows.net"]
    switzerlandnorth   = ["prod-switzerlandnorth-observabilityeventhubs.servicebus.windows.net", "prod-switzerlandwest-observabilityeventhubs.servicebus.windows.net"]
    uaenorth           = ["prod-uaenorth-observabilityeventhubs.servicebus.windows.net"]
    uksouth            = ["prod-uksouthc2-observabilityeventhubs.servicebus.windows.net", "prod-ukwest-observabilityeventhubs.servicebus.windows.net"]
    ukwest             = ["prod-ukwest-observabilityeventhubs.servicebus.windows.net"]
    usgovarizona       = ["prod-usgovarizona-observabilityeventhubs.servicebus.usgovcloudapi.net"]
    usgovvirginia      = ["prod-usgovvirginia-observabilityeventhubs.servicebus.usgovcloudapi.net"]
    westcentralus      = ["prod-westcentralus-observabilityeventhubs.servicebus.windows.net"]
    westeurope         = ["prod-westeurope-observabilityeventhubs.servicebus.windows.net", "prod-westeuc2-observabilityeventhubs.servicebus.windows.net"]
    westindia          = ["prod-centralindia-observabilityeventhubs.servicebus.windows.net"]
    westus             = ["prod-westus-observabilityeventhubs.servicebus.windows.net", "prod-westus2c2-observabilityeventhubs.servicebus.windows.net"]
    westus2            = ["prod-westus2c3-observabilityeventhubs.servicebus.windows.net", "prod-westus-observabilityeventhubs.servicebus.windows.net"]
    westus3            = ["prod-westus3-observabilityeventhubs.servicebus.windows.net"]
  }

  databricks_eventhub_fqdns = lookup(local.databricks_eventhub_endpoints, lower(replace(var.location, " ", "")), [])

  # Storage goes through the spoke subnets' service endpoint policy when SRA creates the spoke VNet; otherwise the
  # firewall must allow the Storage service tag.
  storage_service_endpoint_policy = var.classic_storage_access.service_endpoint_policy && var.workspace_vnet != null

  # Firewall egress for Azure data services, used by the hub firewall and by spoke rules on a BYO hub.
  classic_egress = {
    storage_service_tag = !local.storage_service_endpoint_policy
    sql_service_tag     = var.legacy_hive_metastore_access
    eventhub_fqdns      = local.databricks_eventhub_fqdns
  }
}
