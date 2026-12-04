# METADATA
# title: Storage accounts SRA creates (Unity Catalog, flow logs)
# description: >-
#   The workspace root (DBFS) account is managed by Azure Databricks and covered by the workspace rules.
package sra.storage

import data.sra.lib

accounts := lib.resources("azurerm_storage_account")

# SRA-ST-001: encrypted transport only.
# METADATA
# title: Blocking SRA storage rules
# scope: document
# entrypoint: true
deny contains lib.msg(
	"SRA-ST-001", "SC-8", r,
	"https_traffic_only_enabled must be true and min_tls_version TLS1_2",
) if {
	some r in accounts
	not tls_ok(r.change.after)
}

# SRA-ST-002: no anonymous blob access, no replication to other tenants.
deny contains lib.msg("SRA-ST-002", "AC-3", r, $"{attr} must be false") if {
	some r in accounts
	some attr in ["allow_nested_items_to_be_public", "cross_tenant_replication_enabled"]
	not r.change.after[attr] == false
}

# SRA-ST-003: Microsoft Entra ID only; account keys and account-key SAS are off.
deny contains lib.msg("SRA-ST-003", "IA-2", r, "shared_access_key_enabled must be false") if {
	some r in accounts
	not r.change.after.shared_access_key_enabled == false
	not lib.excepted("SRA-ST-003", r)
}

# SRA-ST-004: reached through private endpoints only.
deny contains lib.msg("SRA-ST-004", "SC-7", r, "public_network_access must be Disabled") if {
	some r in accounts
	r.change.after.public_network_access != "Disabled"
	not lib.excepted("SRA-ST-004", r)
}

# SRA-ST-004 also covers the firewall, which must deny by default even where the endpoint may be public.
deny contains lib.msg("SRA-ST-004", "SC-7", r, "network_rules.default_action must be Deny") if {
	some r in accounts
	not r.change.after.network_rules[0].default_action == "Deny"
}

# SRA-ST-005: double encryption at rest.
deny contains lib.msg("SRA-ST-005", "SC-28", r, "infrastructure_encryption_enabled must be true") if {
	some r in accounts
	not r.change.after.infrastructure_encryption_enabled == true
}

# SRA-ST-006: customer-managed key. Checked per module because the key is a separate resource whose IDs are only
# known at apply; each module in SRA holds one account and its key.
deny contains lib.msg(
	"SRA-ST-006", "SC-12", r,
	"no azurerm_storage_account_customer_managed_key in the same module",
) if {
	some r in accounts
	count(lib.resources_in("azurerm_storage_account_customer_managed_key", lib.module_of(r))) == 0
	not lib.excepted("SRA-ST-006", r)
}

# SRA-ST-007: soft delete for blobs and containers, at least 7 days.
deny contains lib.msg("SRA-ST-007", "CP-9", r, $"{policy} must be at least 7 days") if {
	some r in accounts
	some policy in ["delete_retention_policy", "container_delete_retention_policy"]
	retention_days(r.change.after, policy) < 7
}

tls_ok(after) if {
	after.https_traffic_only_enabled == true
	after.min_tls_version == "TLS1_2"
}

# 0 when the policy (or blob_properties itself) is absent, i.e. soft delete is off.
retention_days(after, policy) := days if {
	days := after.blob_properties[0][policy][0].days
} else := 0
