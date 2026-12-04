package sra.storage_test

import data.sra.fixtures as f
import data.sra.storage

# A storage account plus its customer-managed key in module.cat.
sa(overrides) := [
	f.change_in(
		"module.cat", "module.cat.azurerm_storage_account.uc", "azurerm_storage_account",
		object.union(f.storage, overrides), {},
	),
	f.change_in(
		"module.cat", "module.cat.azurerm_storage_account_customer_managed_key.uc[0]",
		"azurerm_storage_account_customer_managed_key", {}, {},
	),
]

test_compliant_account_passes if count(storage.deny) == 0 with input as f.plan(sa({}))

test_st001_old_tls if f.has(storage.deny, "SRA-ST-001") with input as f.plan(sa({"min_tls_version": "TLS1_0"}))

test_st002_public_blobs if {
	f.has(storage.deny, "SRA-ST-002") with input as f.plan(sa({"allow_nested_items_to_be_public": true}))
}

test_st003_shared_key if {
	f.has(storage.deny, "SRA-ST-003") with input as f.plan(sa({"shared_access_key_enabled": true}))
}

test_st004_public_endpoint if {
	f.has(storage.deny, "SRA-ST-004") with input as f.plan(sa({"public_network_access": "Enabled"}))
}

test_st004_firewall_allow if {
	f.has(storage.deny, "SRA-ST-004") with input as f.plan(sa({"network_rules": [{"default_action": "Allow"}]}))
}

test_st005_single_encryption if {
	f.has(storage.deny, "SRA-ST-005") with input as f.plan(sa({"infrastructure_encryption_enabled": false}))
}

test_st006_no_cmk if f.has(storage.deny, "SRA-ST-006") with input as f.plan([sa({})[0]])

test_st007_short_soft_delete if {
	props := [{"delete_retention_policy": [{"days": 1}], "container_delete_retention_policy": [{"days": 30}]}]
	f.has(storage.deny, "SRA-ST-007") with input as f.plan(sa({"blob_properties": props}))
}

test_st007_no_blob_properties if f.has(storage.deny, "SRA-ST-007") with input as f.plan(sa({"blob_properties": []}))

test_st007_missing_soft_delete if {
	props := [{"delete_retention_policy": [], "container_delete_retention_policy": [{"days": 30}]}]
	f.has(storage.deny, "SRA-ST-007") with input as f.plan(sa({"blob_properties": props}))
}

# The recorded exceptions cover the flow log account (any index) and nothing else.
flow_logs(address) := f.change_in(
	"module.hub[0]", address, "azurerm_storage_account",
	object.union(f.storage, {"shared_access_key_enabled": true, "public_network_access": "Enabled"}), {},
)

test_flow_log_exceptions_apply if {
	changes := [flow_logs("module.hub[0].azurerm_storage_account.flow_logs[0]")]
	count(storage.deny) == 0 with input as f.plan(changes)
}

test_exceptions_do_not_leak_to_other_accounts if {
	denies := storage.deny with input as f.plan([flow_logs("module.hub[0].azurerm_storage_account.other[0]")])
	f.has(denies, "SRA-ST-003")
	f.has(denies, "SRA-ST-004")
	f.has(denies, "SRA-ST-006")
}

test_exception_does_not_cover_firewall_default if {
	r := f.change_in(
		"module.hub[0]", "module.hub[0].azurerm_storage_account.flow_logs[0]", "azurerm_storage_account",
		object.union(f.storage, {"network_rules": [{"default_action": "Allow"}]}), {},
	)
	f.has(storage.deny, "SRA-ST-004") with input as f.plan([r])
}
