package sra.keyvault_test

import data.sra.fixtures as f
import data.sra.keyvault

kv(overrides) := f.change("azurerm_key_vault.kv", "azurerm_key_vault", object.union(f.key_vault, overrides))

key(overrides) := f.change("azurerm_key_vault_key.k", "azurerm_key_vault_key", object.union(f.key, overrides))

test_compliant_vault_and_key_pass if {
	count(keyvault.deny) == 0 with input as f.plan([kv({}), key({})])
	count(keyvault.warn) == 0 with input as f.plan([kv({}), key({})])
}

test_kv001_no_purge_protection if {
	f.has(keyvault.deny, "SRA-KV-001") with input as f.plan([kv({"purge_protection_enabled": false})])
}

test_kv001_short_soft_delete if {
	f.has(keyvault.deny, "SRA-KV-001") with input as f.plan([kv({"soft_delete_retention_days": 7})])
}

test_kv002_access_policies if {
	f.has(keyvault.deny, "SRA-KV-002") with input as f.plan([kv({"rbac_authorization_enabled": false})])
}

test_kv003_firewall_allow if {
	f.has(keyvault.deny, "SRA-KV-003") with input as f.plan([kv({"network_acls": [{"default_action": "Allow"}]})])
}

test_kv004_public_access if {
	f.has(keyvault.warn, "SRA-KV-004") with input as f.plan([kv({"public_network_access_enabled": true})])
}

test_kv005_software_key if f.has(keyvault.deny, "SRA-KV-005") with input as f.plan([key({"key_type": "RSA"})])

test_kv005_small_key if f.has(keyvault.deny, "SRA-KV-005") with input as f.plan([key({"key_size": 1024})])

test_kv006_no_rotation if f.has(keyvault.deny, "SRA-KV-006") with input as f.plan([key({"rotation_policy": []})])
