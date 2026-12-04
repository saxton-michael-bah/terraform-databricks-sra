# METADATA
# title: Key Vault and the customer-managed keys in it
package sra.keyvault

import data.sra.lib

vaults := lib.resources("azurerm_key_vault")

keys := lib.resources("azurerm_key_vault_key")

# SRA-KV-001: keys cannot be destroyed outright, by accident or by an attacker.
# METADATA
# title: Blocking SRA Key Vault rules
# scope: document
# entrypoint: true
deny contains lib.msg("SRA-KV-001", "CP-9", r, "purge_protection_enabled must be true") if {
	some r in vaults
	not r.change.after.purge_protection_enabled == true
}

deny contains lib.msg("SRA-KV-001", "CP-9", r, $"soft_delete_retention_days must be 90, got {days}") if {
	some r in vaults
	days := r.change.after.soft_delete_retention_days
	days < 90
}

# SRA-KV-002: Azure RBAC rather than vault access policies, so access is governed and audited like every other role.
deny contains lib.msg("SRA-KV-002", "AC-3", r, "rbac_authorization_enabled must be true") if {
	some r in vaults
	not r.change.after.rbac_authorization_enabled == true
}

# SRA-KV-003: the vault firewall denies by default.
deny contains lib.msg("SRA-KV-003", "SC-7", r, "network_acls.default_action must be Deny") if {
	some r in vaults
	not r.change.after.network_acls[0].default_action == "Deny"
}

# SRA-KV-005: keys are HSM-backed and RSA keys are at least 2048 bits (NIST SP 800-57).
deny contains lib.msg("SRA-KV-005", "SC-12", r, $"key_type must be RSA-HSM or EC-HSM, got {key_type}") if {
	some r in keys
	key_type := r.change.after.key_type
	not key_type in {"RSA-HSM", "EC-HSM"}
}

deny contains lib.msg("SRA-KV-005", "SC-12", r, $"RSA key_size must be at least 2048, got {size}") if {
	some r in keys
	r.change.after.key_type == "RSA-HSM"
	size := r.change.after.key_size
	size < 2048
}

# SRA-KV-006: keys rotate automatically.
deny contains lib.msg("SRA-KV-006", "SC-12", r, "rotation_policy.automatic must be set") if {
	some r in keys
	not r.change.after.rotation_policy[0].automatic[0].time_after_creation
}

# SRA-KV-004: public access is only meant for bootstrapping from outside the hub (key_vault_allowed_ip_ranges).
# METADATA
# title: SRA Key Vault warnings
# scope: document
# entrypoint: true
warn contains lib.msg(
	"SRA-KV-004", "SC-7", r,
	"public network access is on; remove key_vault_allowed_ip_ranges once Terraform runs from a private runner",
) if {
	some r in vaults
	r.change.after.public_network_access_enabled == true
}
