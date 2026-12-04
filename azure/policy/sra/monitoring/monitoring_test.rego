package sra.monitoring_test

import data.sra.fixtures as f
import data.sra.monitoring

law(overrides) := f.change(
	"azurerm_log_analytics_workspace.l", "azurerm_log_analytics_workspace",
	object.union(f.log_analytics, overrides),
)

test_compliant_log_analytics_passes if {
	count(monitoring.deny) == 0 with input as f.plan([law({})])
	count(monitoring.warn) == 0 with input as f.plan([law({})])
}

test_log001_short_retention if {
	f.has(monitoring.deny, "SRA-LOG-001") with input as f.plan([law({"retention_in_days": 90})])
}

test_log002_shared_keys if {
	f.has(monitoring.deny, "SRA-LOG-002") with input as f.plan([law({"local_authentication_enabled": true})])
}

test_log003_public_ingestion if {
	f.has(monitoring.warn, "SRA-LOG-003") with input as f.plan([law({"internet_ingestion_access_type": "Enabled"})])
}
