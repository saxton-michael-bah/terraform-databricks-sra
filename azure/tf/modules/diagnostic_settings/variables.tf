variable "targets" {
  type = map(object({
    resource_id      = string
    destination_type = optional(string)
  }))
  description = "(Required) Resources to configure, keyed by a static name. destination_type is \"Dedicated\" for resource-specific tables, or null for the AzureDiagnostics table."
}

variable "log_analytics_workspace_id" {
  type        = string
  description = "(Required) Log Analytics workspace that receives the logs and metrics"
}

variable "name" {
  type        = string
  description = "(Optional) Name of the diagnostic setting created on each resource"
  default     = "sra-diagnostics"
}
