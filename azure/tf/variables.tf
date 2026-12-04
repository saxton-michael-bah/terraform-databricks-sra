variable "azure_environment" {
  type        = string
  description = "(Optional) The Azure cloud environment to deploy into. Sets environment on the azurerm, azapi, and azuread providers, azure_environment on the databricks providers, and derives the private DNS zone names"
  default     = "public"

  validation {
    condition     = contains(["public", "usgovernment"], var.azure_environment)
    error_message = "azure_environment must be one of: public, usgovernment."
  }
}

variable "databricks_account_id" {
  type        = string
  description = "(Required) The Databricks account ID target for account-level operations"
}

variable "databricks_metastore_id" {
  type        = string
  default     = null
  description = "(Optional) Metastore ID to use for all workspaces created, required if create_hub is false"

  validation {
    condition     = var.create_hub ? true : var.databricks_metastore_id != null
    error_message = "If var.create_hub is false, you must provide databricks_metastore_id"
  }
}

variable "location" {
  type        = string
  description = "(Required) The Azure region for the hub and spoke deployment"
}

variable "create_hub" {
  type        = bool
  description = "(Optional) Whether to create the hub infrastructure. If false, hub configuration must be provided via workspace_config and spoke_config."
  default     = true
}

variable "hub_vnet_cidr" {
  type        = string
  description = "(Optional) The CIDR block for the hub Virtual Network - required if create_hub is true"
  default     = ""
  validation {
    condition     = var.create_hub ? length(var.hub_vnet_cidr) > 0 : true
    error_message = "hub_vnet_cidr is required if create_hub is true"
  }
}

variable "existing_hub_vnet" {
  type = object({
    route_table_id = string
    vnet_id        = string
  })
  description = "(Optional) Existing hub VNET details, required if create_hub is false"
  default     = null
}

variable "hub_resource_suffix" {
  type        = string
  description = "(Optional) Resource suffix for naming resources in hub - required if create_hub is true"
  default     = ""
  validation {
    condition     = var.create_hub ? length(var.hub_resource_suffix) > 0 : true
    error_message = "hub_resource_suffix is required if create_hub is true"
  }
}

# ------------------------------------------------------------------
# The below variables control which internet URLs workspaces can reach. By default no URL is allowed, so SAT will not work
# unless the required URLs are added (see below). Classic compute can still reach every Azure Storage account and Event
# Hubs namespace in the region (and Azure SQL on 3306): the firewall allows those whole service tags (modules/hub/firewall.tf).
# Data can therefore leave to storage accounts outside your organisation unless those rules are narrowed.
#
# Common package registries: ["python.org", "*.python.org", "pypi.org", "*.pypi.org", "pythonhosted.org", "*.pythonhosted.org", "cran.r-project.org", "*.cran.r-project.org", "r-project.org", ]
# Scala/Java (Maven Central): ["repo1.maven.org", "*.maven.org", "repo.maven.apache.org", "*.maven.apache.org"]
#   (add "repos.spark-packages.org" if installing Spark Packages, which Databricks also searches by default)
# SAT Required URLs (classic): ["management.azure.com", "login.microsoftonline.com", "python.org", "*.python.org", "pypi.org", "*.pypi.org", "pythonhosted.org", "*.pythonhosted.org"]
# SAT Required URLs (serverless): ["management.azure.com", "login.microsoftonline.com", "python.org", "pypi.org", "pythonhosted.org"]
# Note: This also applies to classic compute in the WEBAUTH workspace
variable "allowed_fqdns" {
  type        = list(string)
  description = "(Optional) List of FQDNs to allow from spoke workspace."
  default     = []
  validation {
    condition     = var.sat_configuration.enabled && !var.sat_configuration.run_on_serverless ? length(setsubtract(["management.azure.com", "login.microsoftonline.com", "python.org", "*.python.org", "pypi.org", "*.pypi.org", "pythonhosted.org", "*.pythonhosted.org"], var.allowed_fqdns)) == 0 : true
    error_message = "Since SAT is enabled and is not running on serverless, you must include SAT-required URLs in the allowed_fqdns variable."
  }
}

# This is for allowing the hub workspace to access a separate list of URLs from serverless (e.g. for SAT)
variable "hub_allowed_urls" {
  type        = set(string)
  description = "(Optional) List of URLs to allow serverless compute in the hub (webauth) workspace access to."
  default     = []

  validation {
    condition     = var.sat_configuration.enabled && var.sat_configuration.run_on_serverless ? length(setsubtract(["management.azure.com", "login.microsoftonline.com", "python.org", "pypi.org", "pythonhosted.org"], var.hub_allowed_urls)) == 0 : true
    error_message = "Since SAT is enabled and running on serverless you must include SAT-required URLs in the hub_allowed_urls variable."
  }
}
# ------------------------------------------------------------------
# Workspace Variables
variable "create_workspace_resource_group" {
  type        = string
  description = "(Optional) Should a resource group be created for this workspace? If false, resource_group_name must be provided."
  default     = true
}

variable "existing_resource_group_name" {
  type        = string
  description = "(Optional) Existing resource group name, if using one"
  default     = null
}

variable "resource_suffix" {
  type        = string
  description = "(Required) Suffix to use for naming Azure resources (e.g. dbx-dev, sra, etc.)"
}

variable "create_workspace_vnet" {
  type        = bool
  description = "(Optional) Whether to create SRA-managed workspace VNET. If true, workspace_vnet must be provided; if false, existing_workspace_vnet must be provided."
  default     = true
}

variable "workspace_vnet" {
  type = object({
    cidr               = string
    new_bits           = optional(number, null)
    encryption_enabled = optional(bool, false)
  })
  description = "(Optional) Spoke network configuration - required when create_workspace_vnet is true. encryption_enabled toggles Azure VNET encryption (AllowUnencrypted enforcement) on the spoke VNET; it is force-enabled when workspace_security_compliance.compliance_security_profile_enabled is true."
  default     = null

  validation {
    condition     = var.create_workspace_vnet ? var.workspace_vnet != null : true
    error_message = "workspace_vnet must be provided when create_workspace_vnet is true"
  }
  validation {
    condition     = !var.create_workspace_vnet ? var.workspace_vnet == null : true
    error_message = "workspace_vnet must not be provided when create_workspace_vnet is false"
  }
}

variable "existing_workspace_vnet" {
  type = object({
    network_configuration = object({
      virtual_network_id                                   = string
      private_subnet_id                                    = string
      public_subnet_id                                     = string
      private_endpoint_subnet_id                           = string
      private_subnet_network_security_group_association_id = string
      public_subnet_network_security_group_association_id  = string
    })
    dns_zone_ids = object({
      backend = string
      dfs     = string
      blob    = string
    })
  })
  description = "(Optional) Existing network configuration - required when create_workspace_vnet is false"
  default     = null

  validation {
    condition     = !var.create_workspace_vnet ? var.existing_workspace_vnet != null : true
    error_message = "existing_workspace_vnet must be provided when create_workspace_vnet is false"
  }

  validation {
    condition     = var.create_workspace_vnet ? var.existing_workspace_vnet == null : true
    error_message = "existing_workspace_vnet should only be provided when create_workspace_vnet is false"
  }
}

variable "existing_ncc_id" {
  type        = string
  description = "(Optional) ID of an existing NCC to use, required if create_hub is false"
  default     = null

  validation {
    condition     = var.create_hub ? true : var.existing_ncc_id != null
    error_message = "If create_hub is false, then you must provide existing_ncc_id"
  }
}

variable "existing_ncc_name" {
  type        = string
  description = "(Optional) Name of NCC to use"
  default     = null
}

variable "existing_network_policy_id" {
  type        = string
  description = "(Optional) ID of the network policy to use. Required if create_hub is false and create_spoke_network_policy is false."
  default     = null

  validation {
    condition     = var.create_hub ? true : (var.create_spoke_network_policy || var.existing_network_policy_id != null)
    error_message = "If create_hub is false, you must either provide existing_network_policy_id or set create_spoke_network_policy to true."
  }

  validation {
    condition     = var.create_spoke_network_policy ? var.existing_network_policy_id == null : true
    error_message = "existing_network_policy_id must not be provided when create_spoke_network_policy is true. The network policy will be managed by SRA."
  }
}

variable "existing_cmk_ids" {
  type = object({
    key_vault_id            = string
    managed_disk_key_id     = string
    managed_services_key_id = string
    uc_storage_key_id       = optional(string)
  })
  description = "(Optional) Existing CMK IDs - required when create_hub is false and cmk_enabled is true. The key vault must use the Azure RBAC permission model: SRA grants each spoke workspace access to the keys with role assignments, which vaults using access policies ignore. uc_storage_key_id is optional; when set (preferably versionless), the Unity Catalog storage account is encrypted with it."
  default     = null

  validation {
    condition     = !var.create_hub && var.cmk_enabled ? var.existing_cmk_ids != null : true
    error_message = "existing_cmk_ids must be provided when create_hub is false and cmk_enabled is true"
  }
  validation {
    condition     = var.create_hub ? var.existing_cmk_ids == null : true
    error_message = "existing_cmk_ids must not be provided when create_hub is true"
  }
}

variable "cmk_enabled" {
  type        = bool
  description = "(Optional) Whether to enable customer-managed keys (CMK) for workspace encryption. When enabled, managed disks and services will be encrypted with customer-managed keys."
  default     = true
}

variable "workspace_security_compliance" {
  type = object({
    automatic_cluster_update_enabled      = optional(bool, null)
    compliance_security_profile_enabled   = optional(bool, null)
    compliance_security_profile_standards = optional(list(string), [])
    enhanced_security_monitoring_enabled  = optional(bool, null)
  })
  description = "(Optional) Enhanced security compliance configuration for the workspace"
  default     = null

  validation {
    condition     = var.workspace_security_compliance != null && length(var.workspace_security_compliance.compliance_security_profile_standards) > 0 ? var.workspace_security_compliance.compliance_security_profile_enabled == true : true
    error_message = "If a compliance standard is provided in var.workspace_security_compliance.compliance_security_profile_standards, var.workspace_security_compliance.compliance_security_profile_enabled must be true."
  }
}

variable "workspace_name_overrides" {
  type        = map(string)
  description = "(Optional) Override names for workspace resources. Keys should match naming module outputs."
  default     = {}
}

variable "tags" {
  type        = map(string)
  description = "(Optional) Map of tags to attach to resources"
  default     = {}
}

variable "subscription_id" {
  type        = string
  description = "(Required) Azure Subscription ID to deploy into"
}

variable "sat_configuration" {
  type = object({
    enabled           = optional(bool, false)
    schema_name       = optional(string, "sat")
    catalog_name      = optional(string, "sat")
    proxies           = optional(map(any), {})
    run_on_serverless = optional(bool, false)
  })
  default     = {}
  description = "(Optional) Configuration for the SAT customization"

  # SAT runs in the serverless hub workspace, which is not created in Azure Government (see main.tf).
  validation {
    condition     = !(var.sat_configuration.enabled && var.azure_environment == "usgovernment")
    error_message = "SAT is not yet supported when azure_environment is usgovernment because the serverless hub workspace it runs in is not created there."
  }
}

variable "sat_service_principal" {
  type = object({
    client_id            = optional(string, "")
    client_secret        = optional(string, "")
    name                 = optional(string, "spSAT")
    secret_rotation_days = optional(number, 90)
  })
  default = {}
  validation {
    condition     = var.sat_service_principal.secret_rotation_days >= 1 && var.sat_service_principal.secret_rotation_days <= 365
    error_message = "sat_service_principal.secret_rotation_days must be between 1 and 365."
  }
  validation {
    condition     = var.sat_service_principal.client_id == "" && var.sat_service_principal.client_secret == "" || var.sat_service_principal.client_id != "" && var.sat_service_principal.client_secret != ""
    error_message = "Both a client_id and client_secret must be provided for SAT if either are provided"
  }
  description = "(Optional) Service principal configuration for running SAT. If this is not provided, a service principal will be created. The created service principal name can be configured with the name field in this variable. The created principal's secret expires after secret_rotation_days and is replaced on the first apply after that, so apply at least that often while SAT is enabled."
  sensitive   = true
}

# This variable is only used for development purposes - is should not be used/set if deploying SRA in a customer environment
variable "sat_force_destroy" {
  type        = bool
  default     = false
  description = "Used to allow Terraform to force destroy the SAT catalog. This is only used for testing SRA."
}

variable "metastore_force_destroy" {
  type        = bool
  default     = false
  description = "Used to allow Terraform to force destroy the metastore. This is only used for testing SRA."
}

variable "catalog_force_destroy" {
  type        = bool
  default     = false
  description = "Used to allow Terraform to force destroy the catalog. This is only used for testing SRA."
}

# ------------------------------------------------------------------
# Spoke Firewall Rules (BYO Hub with firewall management)
# These variables are used when create_hub = false but you still want
# SRA to manage firewall rules for spoke workspaces on an existing firewall.
variable "create_spoke_firewall_rules" {
  type        = bool
  description = "(Optional) Whether to create firewall rules for spoke workspaces when using a BYO hub. Only valid when create_hub is false."
  default     = false

  validation {
    condition     = var.create_spoke_firewall_rules ? !var.create_hub : true
    error_message = "create_spoke_firewall_rules can only be true when create_hub is false. When create_hub is true, firewall rules are managed by the hub module."
  }
}

variable "existing_firewall_policy_id" {
  type        = string
  description = "(Optional) The ID of the existing Azure Firewall Policy to attach spoke rules to. Required when create_spoke_firewall_rules is true."
  default     = null

  validation {
    condition     = var.create_spoke_firewall_rules ? var.existing_firewall_policy_id != null : true
    error_message = "existing_firewall_policy_id is required when create_spoke_firewall_rules is true."
  }
}

# ------------------------------------------------------------------
# Spoke Network Policy (BYO Hub with serverless management)
# These variables are used when create_hub = false but you still want
# SRA to manage network policies for spoke serverless compute.
variable "create_spoke_network_policy" {
  type        = bool
  description = "(Optional) Whether to create a network policy for spoke serverless compute when using a BYO hub. Only valid when create_hub is false."
  default     = false

  validation {
    condition     = var.create_spoke_network_policy ? !var.create_hub : true
    error_message = "create_spoke_network_policy can only be true when create_hub is false. When create_hub is true, network policies are managed by the hub module."
  }
}

# ------------------------------------------------------------------
# Context-based ingress control
# Restricts which public IP ranges can reach the workspaces governed by SRA-managed network policies (the spoke
# restrictive policy, the BYO-hub spoke policy, and the hub webauth policy). Off unless enabled.
variable "workspace_ingress_control" {
  type = object({
    enabled           = optional(bool, false)
    dry_run           = optional(bool, false)
    allowed_ip_ranges = optional(list(string), [])
  })
  description = "(Optional) Context-based ingress control for SRA-managed network policies. When enabled, public access to the governed workspaces is restricted to allowed_ip_ranges (public IPv4 addresses or CIDRs). Set dry_run to log would-be denials to system.access.inbound_network without blocking requests. Not available in Azure Government yet."
  default     = {}

  validation {
    condition     = !var.workspace_ingress_control.enabled || length(var.workspace_ingress_control.allowed_ip_ranges) > 0
    error_message = "workspace_ingress_control.allowed_ip_ranges must contain at least one IP range when enabled; otherwise all public access would be denied."
  }

  validation {
    condition = alltrue([
      for r in var.workspace_ingress_control.allowed_ip_ranges :
      !strcontains(r, ":") && can(cidrhost(strcontains(r, "/") ? r : "${r}/32", 0))
    ])
    error_message = "workspace_ingress_control.allowed_ip_ranges must contain only IPv4 addresses or IPv4 CIDR ranges."
  }

  validation {
    condition     = !var.workspace_ingress_control.enabled || var.create_hub || var.create_spoke_network_policy
    error_message = "workspace_ingress_control requires an SRA-managed network policy. Set create_hub = true or create_spoke_network_policy = true, or configure ingress on the policy referenced by existing_network_policy_id directly."
  }

  validation {
    condition     = !(var.workspace_ingress_control.enabled && var.azure_environment == "usgovernment")
    error_message = "Context-based ingress control is not available in Azure Government. Use workspace IP access lists instead."
  }
}

# ------------------------------------------------------------------
# Service Direct (inbound Private Link for performance-intensive services such as Lakebase Autoscaling and Zerobus
# Ingest). Requires the "Private Connectivity for Performance-Intensive Services" account preview.
variable "create_service_direct_private_endpoint" {
  type        = bool
  description = "(Optional) Create a Service Direct private endpoint in the hub, register it with the Databricks account, and publish <region>.service-direct in the hub and spoke privatelink.azuredatabricks.net zones. Requires create_hub = true and the 'Private Connectivity for Performance-Intensive Services' account preview. Not available in Azure Government."
  default     = false

  validation {
    condition     = !var.create_service_direct_private_endpoint || var.create_hub
    error_message = "create_service_direct_private_endpoint requires create_hub = true, because the Service Direct private endpoint is created in the hub VNet."
  }

  validation {
    condition     = !(var.create_service_direct_private_endpoint && var.azure_environment == "usgovernment")
    error_message = "Service Direct private endpoints are not available in Azure Government."
  }

  validation {
    condition     = !var.create_service_direct_private_endpoint || var.azure_environment == "usgovernment" || contains(local.service_direct_regions, var.location)
    error_message = "Service Direct private endpoints are not available in this location. See the supported regions at https://learn.microsoft.com/en-us/azure/databricks/resources/ip-domain-region#service-direct-resource-ids"
  }
}

# ------------------------------------------------------------------
# Security hardening
variable "hub_firewall_sku" {
  type        = string
  description = "(Optional) SKU tier of the hub Azure Firewall: Basic, Standard, or Premium. Premium adds IDPS (enabled in Deny mode) and TLS inspection, which NIST SI-4 and most regulated baselines expect."
  default     = "Standard"

  validation {
    condition     = contains(["Basic", "Standard", "Premium"], var.hub_firewall_sku)
    error_message = "hub_firewall_sku must be one of Basic, Standard, or Premium."
  }
}

variable "key_vault_allowed_ip_ranges" {
  type        = list(string)
  description = "(Optional) Public IPs or CIDRs allowed through the hub CMK key vault firewall. Terraform creates keys through the vault's data plane, so a runner outside the hub VNet must be listed here for the initial deployment. When empty (recommended once a private runner exists), public network access to the vault is disabled."
  default     = []

  validation {
    condition     = alltrue([for r in var.key_vault_allowed_ip_ranges : can(cidrhost(strcontains(r, "/") ? r : "${r}/32", 0)) && !strcontains(r, ":")])
    error_message = "Each key_vault_allowed_ip_ranges entry must be an IPv4 address or CIDR."
  }
  validation {
    condition     = alltrue([for r in var.key_vault_allowed_ip_ranges : !strcontains(r, "/") || tonumber(split("/", r)[1]) >= 16])
    error_message = "key_vault_allowed_ip_ranges entries must be /16 or narrower; 0.0.0.0/0 or other very wide ranges would open the key vault to the internet."
  }
}

variable "cmk_rotation_period" {
  type        = string
  description = "(Optional) ISO 8601 duration after which the hub customer-managed keys automatically rotate to a new version"
  default     = "P365D"

  validation {
    condition     = can(regex("^P([0-9]+Y)?([0-9]+M)?([0-9]+D)?$", var.cmk_rotation_period)) && var.cmk_rotation_period != "P"
    error_message = "cmk_rotation_period must be an ISO 8601 duration in years, months and/or days, for example P90D or P1Y."
  }
  validation {
    condition     = !can(regex("^P[0-9]+D$", var.cmk_rotation_period)) || tonumber(trimsuffix(trimprefix(var.cmk_rotation_period, "P"), "D")) >= 7
    error_message = "cmk_rotation_period must be at least 7 days (Azure Key Vault's minimum rotation interval)."
  }
}

variable "existing_log_analytics_workspace_id" {
  type        = string
  description = "(Optional) Log Analytics workspace that receives diagnostic logs. Required for diagnostic logging when create_hub is false; when create_hub is true, SRA creates one in the hub unless this is set."
  default     = null
}

variable "log_analytics_retention_days" {
  type        = number
  description = "(Optional) Retention in days for the Log Analytics workspace that SRA creates in the hub. Defaults to one year (OMB M-21-31 active storage)."
  default     = 365
}

variable "storage_soft_delete_retention_days" {
  type        = number
  description = "(Optional) Days that deleted blobs and containers in the Unity Catalog storage accounts are kept before permanent deletion"
  default     = 30
}

variable "hub_firewall_availability_zones" {
  type        = list(string)
  description = "(Optional) Availability zones for the hub Azure Firewall and its public IP. Set to [] in regions without availability zones."
  default     = ["1", "2", "3"]
}

variable "storage_replication_type" {
  type        = string
  description = "(Optional) Replication for the Unity Catalog and flow-log storage accounts. GZRS survives a zone and a region outage; use GRS in regions without availability zones."
  default     = "GZRS"
  validation {
    condition     = contains(["LRS", "ZRS", "GRS", "GZRS", "RAGRS", "RAGZRS"], var.storage_replication_type)
    error_message = "storage_replication_type must be one of LRS, ZRS, GRS, GZRS, RAGRS or RAGZRS."
  }
}

variable "resource_locks_enabled" {
  type        = bool
  description = "(Optional) Add CanNotDelete locks to the Key Vault, firewall, firewall policy, Log Analytics workspace and storage accounts. Terraform removes them before destroying; they block deletion from outside Terraform."
  default     = true
}

variable "flow_logs" {
  type = object({
    enabled                   = optional(bool, true)
    retention_days            = optional(number, 365)
    traffic_analytics_enabled = optional(bool, false)
    network_watcher = optional(object({
      name                = optional(string)
      resource_group_name = optional(string, "NetworkWatcherRG")
      create              = optional(bool, false)
    }), {})
  })
  description = <<-EOT
    (Optional) Virtual network flow logs for the hub and workspace VNets.
    - retention_days: days to keep flow logs in storage (0 keeps them forever).
    - traffic_analytics_enabled: also send processed flows to the Log Analytics workspace every 10 minutes.
    - network_watcher: the regional Network Watcher. Azure normally creates NetworkWatcher_<location> in NetworkWatcherRG
      the first time a VNet is created in a region. Set create = true if your organization disables that; the watcher is
      then created in the hub (or workspace) resource group. There can only be one per region per subscription.
  EOT
  default     = {}
  validation {
    condition     = var.flow_logs.retention_days >= 0 && var.flow_logs.retention_days <= 365
    error_message = "flow_logs.retention_days must be between 0 and 365."
  }
}

variable "existing_flow_log_storage_account_id" {
  type        = string
  description = "(Optional) Storage account for flow logs when create_hub is false. Must be in the same region as the VNets. Without it, flow logs are not created for a BYO hub."
  default     = null
}

variable "alert_email_addresses" {
  type        = list(string)
  description = "(Optional) Email addresses notified of security alerts (firewall threat intelligence and IDPS hits, Key Vault access denials, and deletion or change of security resources). No alerts are created when empty."
  default     = []
}

variable "subscription_baseline" {
  type = object({
    enabled        = optional(bool, false)
    defender_plans = optional(list(string), ["StorageAccounts", "KeyVaults", "Arm", "CloudPosture"])
    nist_policy    = optional(bool, true)
  })
  description = <<-EOT
    (Optional) Subscription-wide controls. Off by default, because they affect every resource in the subscription and
    are often owned by a platform team. When enabled:
    - The subscription Activity Log is sent to the Log Analytics workspace.
    - The listed Microsoft Defender for Cloud plans are set to the Standard (paid) tier.
    - nist_policy: the built-in NIST SP 800-53 Rev. 5 initiative is assigned in audit-only mode (nothing is blocked).
  EOT
  default     = {}
}

# ------------------------------------------------------------------
# Classic compute egress to Azure data services. The firewall is the only egress control for classic compute, so whole
# regional service tags there would let a cluster send data to any storage account, Event Hubs namespace or MySQL server
# in the region, including ones outside your organisation.
variable "classic_storage_access" {
  type = object({
    service_endpoint_policy     = optional(bool, true)
    global_service_endpoint     = optional(bool, false)
    allowed_storage_account_ids = optional(list(string), [])
  })
  description = <<-EOT
    (Optional) How classic compute reaches Azure Storage. With service_endpoint_policy (default) the spoke workspace
    subnets get a Microsoft.Storage service endpoint and a service endpoint policy that allows only Azure Databricks
    managed storage (the /services/Azure/Databricks alias) and allowed_storage_account_ids; the firewall then has no
    Storage rule. Storage accounts reached through private endpoints (DBFS root, Unity Catalog) need not be listed.
    Set global_service_endpoint when the region keeps secondary artifact storage in another region (see
    https://learn.microsoft.com/azure/databricks/resources/ip-domain-region). Requires a workspace created on or after
    14 July 2025, or the feature enabled by your Databricks account team. Set service_endpoint_policy = false to fall
    back to a firewall rule for the regional Storage service tag; it is also used when the spoke VNet is not created
    by SRA (workspace_vnet = null).
  EOT
  default     = {}
}

variable "legacy_hive_metastore_access" {
  type        = bool
  description = "(Optional) Keep the spoke workspace's legacy features (workspace Hive metastore, DBFS root and mounts) and allow classic compute to the regional Sql service tag on TCP 3306, which reaches every Azure Database for MySQL server in the region. When false (default), legacy access is disabled on the workspace and the firewall has no Sql rule."
  default     = false
}
