variable "location" {
  type        = string
  description = "(Required) The location for the hub deployment"
}

variable "public_repos" {
  type        = list(string)
  description = "(Required) List of public repository URLs to allow for spokes"
}

variable "hub_allowed_urls" {
  type        = set(string)
  description = "(Required) List of URLs to allow the hub workspace access to"
}

variable "resource_suffix" {
  type        = string
  description = "(Required) Naming resource_suffix for resources"
}

# Define the variable "tags" with type map of strings and a description
variable "tags" {
  type        = map(string)
  description = "(Optional) Map of tags to attach to resources"
  default     = {}
}

variable "databricks_account_id" {
  type        = string
  description = "(Required) Databricks account ID"
}

variable "is_firewall_enabled" {
  type        = bool
  description = "(Optional - default to true) Enable Firewall for resources"
  default     = true
}

variable "firewall_sku" {
  type        = string
  description = "(Optional) SKU tier of the Firewall. Possible values are Premium, Standard and Basic"
  default     = "Standard"
}

variable "is_kms_enabled" {
  type        = bool
  description = "(Optional - default to true) Enable KMS (Azure Key Vault) encryption for resources"
  default     = true
}

variable "client_config" {
  type        = any
  description = "(Required) Result of data block `azurerm_client_config current`"
}

variable "is_unity_catalog_enabled" {
  type        = bool
  description = "(Optional - default to true) Enable creation of new UC"
  default     = true
}

variable "databricks_app_reg" {
  type        = any
  description = "(Required) Result of data block data.azuread_application_published_app_ids.well_known.result['AzureDataBricks']"
}

variable "resource_group_name" {
  type        = string
  description = "(Required) Name of the resource group to use for this firewall"
}

variable "vnet_cidr" {
  type        = string
  description = "(Required) The CIDR block for the hub Virtual Network"
  validation {
    condition     = tonumber(split("/", var.vnet_cidr)[1]) > 15 && tonumber(split("/", var.vnet_cidr)[1]) < 25
    error_message = "CIDR block must be between /16 and /24, inclusive"
  }
}

variable "virtual_network_peerings" {
  type = map(object({
    name                      = optional(string, "")
    remote_virtual_network_id = string
  }))
  description = "(Optional) Map of virtual network peers to create from hub to spokes"
  default     = {}
}

variable "force_destroy" {
  type        = bool
  description = "(Optional) Run a force destroy on the metastore if it is not empty. ONLY WORKS IF SET WHEN METASTORE IS CREATED"
  default     = false
}

variable "private_dns_zone_names" {
  type = object({
    backend   = optional(string, "privatelink.azuredatabricks.net")
    dfs       = optional(string, "privatelink.dfs.core.windows.net")
    blob      = optional(string, "privatelink.blob.core.windows.net")
    key_vault = optional(string, "privatelink.vaultcore.azure.net")
  })
  description = "(Optional) Names of the private DNS zones created in the hub for the Databricks backend, DBFS DFS, DBFS blob, and Key Vault private endpoints. Defaults to the Azure Commercial zone names"
  default     = {}
}

variable "network_policy_ingress" {
  type        = any
  description = "(Optional) Context-based ingress policy applied to the hub and spoke network policies. Built by the root module from workspace_ingress_control; null leaves ingress unmanaged."
  default     = null
}

variable "network_policy_ingress_dry_run" {
  type        = any
  description = "(Optional) Context-based ingress policy applied in dry run mode to the hub and spoke network policies. Built by the root module from workspace_ingress_control; null disables dry run."
  default     = null
}

variable "is_service_direct_enabled" {
  type        = bool
  description = "(Optional) Create and register a Service Direct private endpoint (inbound Private Link for performance-intensive services) in the hub privatelink subnet"
  default     = false
}

variable "key_vault_allowed_ip_ranges" {
  type        = list(string)
  description = "(Optional) Public IPs or CIDRs allowed through the CMK key vault firewall, typically the Terraform runner during the initial deployment. When empty, public network access to the vault is disabled and it is reachable only through its private endpoint and by Azure trusted services."
  default     = []
}

variable "key_rotation_period" {
  type        = string
  description = "(Optional) ISO 8601 duration after which the customer-managed keys automatically rotate to a new version"
  default     = "P365D"
}

variable "firewall_availability_zones" {
  type        = list(string)
  description = "(Optional) Availability zones for the Azure Firewall and its public IP. Use [] in regions without availability zones."
  default     = ["1", "2", "3"]
}

variable "flow_log_storage_enabled" {
  type        = bool
  description = "(Optional) Create a storage account for virtual network flow logs"
  default     = true
}

variable "storage_replication_type" {
  type        = string
  description = "(Optional) Replication for the flow-log storage account"
  default     = "GZRS"
}

variable "classic_egress" {
  type = object({
    storage_service_tag = optional(bool, false)
    sql_service_tag     = optional(bool, false)
    eventhub_fqdns      = optional(list(string), [])
  })
  description = "(Optional) Azure data service egress for classic compute. storage_service_tag and sql_service_tag add network rules for the whole regional service tag; leave them false when storage goes through a service endpoint policy and legacy Hive metastore access is disabled. eventhub_fqdns are the Azure Databricks observability Event Hubs endpoints for the region; when empty, the regional EventHub service tag is allowed instead."
  default     = {}
}
