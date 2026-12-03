variable "sra_state" {
  type = object({
    backend = string
    config  = map(string)
  })
  description = "Where to read the SRA stack's state (its spoke_platform output). Same arguments as a terraform_remote_state data source."
  default = {
    backend = "local"
    config  = { path = "../../tf/terraform.tfstate" }
  }
}

variable "catalog_name" {
  type        = string
  description = "(Optional) Unity Catalog catalog for the hunting platform"
  default     = "hunt"
  validation {
    condition     = can(regex("^[a-z][a-z0-9_]{0,62}$", var.catalog_name))
    error_message = "catalog_name must be lowercase letters, digits or underscores."
  }
}

variable "resource_suffix" {
  type        = string
  description = "Suffix for Azure resource names of the hunting platform. Must make the storage account name globally unique, e.g. \"contosohunt01\"."
  validation {
    condition     = can(regex("^[a-z0-9-]{3,20}$", var.resource_suffix))
    error_message = "resource_suffix must be 3-20 lowercase letters, digits or dashes."
  }
}

variable "pods" {
  type = map(object({
    description = optional(string, "")
  }))
  description = <<-EOT
    Analyst pods. Each key becomes the Databricks account group hunt-pod-<key>; analysts in that group see only the
    tenants assigned to the pod. Group membership is managed outside Terraform (SCIM or the account console).
  EOT
  validation {
    condition     = alltrue([for k in keys(var.pods) : can(regex("^[a-z0-9-]{2,30}$", k))])
    error_message = "Pod keys must be 2-30 lowercase letters, digits or dashes."
  }
  validation {
    condition     = !anytrue([for k in keys(var.pods) : startswith(k, "isolation-")])
    error_message = "Pod keys starting with isolation- are reserved for the isolation test."
  }
}

variable "tenants" {
  type = map(object({
    entra_tenant_id = string
    eventhub_fqdn   = string
    eventhub_name   = string
    consumer_group  = optional(string, "databricks-hunt")
    pod             = string
    enabled         = optional(bool, true)
  }))
  description = <<-EOT
    Customer tenant registry, the single source of truth for ingestion, egress and analyst access. The map key is the
    tenant_id stamped on every row ingested for that customer; it never comes from the data itself.
    - entra_tenant_id: the customer's Microsoft Entra tenant, used for the token and to cross-check record tenantId
    - eventhub_fqdn:   the customer's Event Hubs namespace host, e.g. contoso-hunt.servicebus.windows.net
    - eventhub_name:   the event hub the Defender XDR streaming API writes to
    - pod:             the analyst pod (key of var.pods) serving this customer
    - enabled = false stops ingestion and removes egress, but keeps the data and the pod mapping
  EOT
  default     = {}
  validation {
    condition     = alltrue([for k in keys(var.tenants) : can(regex("^[a-z][a-z0-9_]{2,39}$", k))])
    error_message = "Tenant keys must start with a letter and be 3-40 lowercase letters, digits or underscores."
  }
  validation {
    condition     = alltrue([for t in values(var.tenants) : can(regex("^[a-z0-9-]+\\.servicebus\\.(windows\\.net|usgovcloudapi\\.net)$", t.eventhub_fqdn))])
    error_message = "eventhub_fqdn must be an Event Hubs namespace host such as <namespace>.servicebus.windows.net."
  }
  validation {
    condition     = alltrue([for t in values(var.tenants) : can(regex("^[0-9a-f-]{36}$", t.entra_tenant_id))])
    error_message = "entra_tenant_id must be a tenant GUID."
  }
  validation {
    condition     = alltrue([for t in values(var.tenants) : contains(keys(var.pods), t.pod)])
    error_message = "Each tenant's pod must be a key of var.pods."
  }
  validation {
    condition     = !anytrue([for k in keys(var.tenants) : startswith(k, "zz_isolation")])
    error_message = "Tenant keys starting with zz_isolation are reserved for the isolation test."
  }
  # Two tenant keys reading the same source would stamp one customer's data as another's.
  validation {
    condition     = length(distinct([for t in values(var.tenants) : lower("${t.eventhub_fqdn}/${t.eventhub_name}")])) == length(var.tenants)
    error_message = "Each tenant must read a different event hub (eventhub_fqdn + eventhub_name)."
  }
  validation {
    condition     = length(distinct([for t in values(var.tenants) : lower(t.entra_tenant_id)])) == length(var.tenants)
    error_message = "Each tenant must have a different entra_tenant_id."
  }
}

variable "fleet_group_name" {
  type        = string
  description = "(Optional) Account group that sees every tenant: the platform service principal, and humans only through just-in-time elevation"
  default     = "hunt-fleet"
  validation {
    condition     = can(regex("^[A-Za-z0-9._-]{1,128}$", var.fleet_group_name))
    error_message = "Group names may contain only letters, digits, dot, underscore and dash (they are embedded in SQL)."
  }
}

variable "admins_group_name" {
  type        = string
  description = "(Optional) Account group with full control of the hunting catalog (break-glass, just-in-time membership)"
  default     = "hunt-platform-admins"
  validation {
    condition     = can(regex("^[A-Za-z0-9._-]{1,128}$", var.admins_group_name))
    error_message = "Group names may contain only letters, digits, dot, underscore and dash (they are embedded in SQL)."
  }
}

variable "ingest_app_display_name" {
  type        = string
  description = "(Optional) Display name of the multi-tenant Entra app customers grant read access on their event hub"
  default     = "Managed Hunting Ingestion"
}

variable "ingest_secret_rotation_days" {
  type        = number
  description = "(Optional) Days before the ingestion app's client secret is replaced on the next apply"
  default     = 90
}

variable "egress_rule_collection_priority" {
  type        = number
  description = "(Optional) Priority of the firewall rule collection group that allows the pipeline to reach customer event hubs. SRA uses 200 (hub) and 300 (BYO spoke)."
  default     = 400
}

variable "resource_lock_enabled" {
  type        = bool
  description = "(Optional) Add a CanNotDelete lock to the hunting storage account"
  default     = true
}

variable "force_destroy" {
  type        = bool
  description = "(Optional) Allow destroying the catalog while it still contains data. Testing only."
  default     = false
}

variable "analyst_views" {
  type = map(object({
    source        = string
    tenant_scoped = optional(bool, true)
    comment       = optional(string, "")
  }))
  description = <<-EOT
    Pipeline tables published to analysts, keyed by view name in the analyst schema. Analysts cannot read any pipeline
    table that is not listed here.
    - source: <schema>.<table> written by the pipeline bundle.
    - tenant_scoped = true (default): the table has a tenant_id column; the view returns only the reader's tenants.
      Allowed sources: silver and detections.
    - tenant_scoped = false: published unfiltered to every analyst. Allowed only from intel, which must never hold
      tenant_id or raw telemetry.
  EOT
  default     = {}
  validation {
    condition     = alltrue([for k in keys(var.analyst_views) : can(regex("^[a-z][a-z0-9_]{0,99}$", k))])
    error_message = "View names must be lowercase letters, digits or underscores."
  }
  validation {
    condition = alltrue([for v in values(var.analyst_views) :
      v.tenant_scoped ? can(regex("^(silver|detections)\\.[a-z0-9_]+$", v.source)) : can(regex("^intel\\.[a-z0-9_]+$", v.source))
    ])
    error_message = "Tenant-scoped views must read silver.<table> or detections.<table>; unfiltered views may only read intel.<table>."
  }
}

variable "warehouse_size" {
  type        = string
  description = "(Optional) Size of the serverless SQL warehouse analysts use and Terraform uses to publish views"
  default     = "Small"
}

variable "alert_email_addresses" {
  type        = list(string)
  description = "Notified when the isolation test fails. Required: a failing isolation test must reach someone."
  validation {
    condition     = length(var.alert_email_addresses) > 0
    error_message = "Set at least one alert email address."
  }
}
