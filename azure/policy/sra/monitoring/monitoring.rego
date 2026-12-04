# METADATA
# title: Central logging (Log Analytics)
package sra.monitoring

import data.sra.lib

log_workspaces := lib.resources("azurerm_log_analytics_workspace")

# SRA-LOG-001: keep audit logs for a year (OMB M-21-31 requires 12 months of active storage).
# METADATA
# title: Blocking SRA monitoring rules
# scope: document
# entrypoint: true
deny contains lib.msg("SRA-LOG-001", "AU-11", r, $"retention_in_days must be at least 365, got {days}") if {
	some r in log_workspaces
	days := r.change.after.retention_in_days
	days < 365
}

# SRA-LOG-002: Microsoft Entra ID only; no workspace shared keys.
deny contains lib.msg("SRA-LOG-002", "IA-2", r, "local_authentication_enabled must be false") if {
	some r in log_workspaces
	not r.change.after.local_authentication_enabled == false
}

# SRA-LOG-003: without Azure Monitor Private Link Scope, logs are ingested and queried over public endpoints.
# METADATA
# title: SRA monitoring warnings
# scope: document
# entrypoint: true
warn contains lib.msg(
	"SRA-LOG-003", "SC-7", r,
	$"{attr} is Enabled; restrict it with Azure Monitor Private Link Scope",
) if {
	some r in log_workspaces
	some attr in ["internet_ingestion_access_type", "internet_query_access_type"]
	r.change.after[attr] == "Enabled"
}
