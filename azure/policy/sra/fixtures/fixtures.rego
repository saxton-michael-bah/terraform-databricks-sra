# METADATA
# title: Builders for unit-test inputs shaped like `terraform show -json` resource_changes
package sra.fixtures

# A planned resource in the root module.
change(address, type, after) := change_in("", address, type, after, {})

# A planned resource in a module. Pass unknown = {"attr": true} for values computed at apply.
change_in(module, address, type, after, unknown) := {
	"address": address,
	"module_address": module,
	"mode": "managed",
	"type": type,
	"change": {"actions": ["create"], "after": after, "after_unknown": unknown},
}

plan(changes) := {"resource_changes": changes}

# True when a set of messages contains one for the given rule ID.
has(messages, id) if {
	some m in messages
	startswith(m, id)
}

# Compliant baselines; tests override one attribute at a time.
workspace := {
	"sku": "premium",
	"custom_parameters": [{"no_public_ip": true}],
	"customer_managed_key_enabled": true,
	"infrastructure_encryption_enabled": true,
	"managed_services_cmk_key_vault_key_id": "https://kv.vault.azure.net/keys/a/1",
	"managed_disk_cmk_key_vault_key_id": "https://kv.vault.azure.net/keys/b/1",
	"network_security_group_rules_required": "NoAzureDatabricksRules",
	"default_storage_firewall_enabled": true,
	"public_network_access_enabled": false,
}

# body.properties of a compliant serverless workspace (azapi_resource, Microsoft.Databricks/workspaces).
serverless_workspace_properties := {
	"computeMode": "Serverless",
	"publicNetworkAccess": "Disabled",
	"encryption": {"entities": {"managedServices": {
		"keySource": "Microsoft.Keyvault",
		"keyVaultProperties": {"keyName": "k", "keyVaultUri": "https://kv.vault.azure.net/", "keyVersion": "1"},
	}}},
}

network_policy := {
	"egress": {"network_access": {
		"restriction_mode": "RESTRICTED_ACCESS",
		"policy_enforcement": {"enforcement_mode": "ENFORCED"},
	}},
	"ingress": null,
}

storage := {
	"https_traffic_only_enabled": true,
	"min_tls_version": "TLS1_2",
	"allow_nested_items_to_be_public": false,
	"cross_tenant_replication_enabled": false,
	"shared_access_key_enabled": false,
	"public_network_access": "Disabled",
	"network_rules": [{"default_action": "Deny"}],
	"infrastructure_encryption_enabled": true,
	"blob_properties": [{
		"delete_retention_policy": [{"days": 30}],
		"container_delete_retention_policy": [{"days": 30}],
	}],
}

key_vault := {
	"purge_protection_enabled": true,
	"soft_delete_retention_days": 90,
	"rbac_authorization_enabled": true,
	"network_acls": [{"default_action": "Deny"}],
	"public_network_access_enabled": false,
}

key := {
	"key_type": "RSA-HSM",
	"key_size": 2048,
	"rotation_policy": [{"automatic": [{"time_after_creation": "P365D"}]}],
}

log_analytics := {
	"retention_in_days": 365,
	"local_authentication_enabled": false,
	"internet_ingestion_access_type": "Disabled",
	"internet_query_access_type": "Disabled",
}

delegated_subnet := {
	"name": "snet-host",
	"default_outbound_access_enabled": false,
	"delegation": [{"service_delegation": [{"name": "Microsoft.Databricks/workspaces"}]}],
}
