# METADATA
# title: Azure Databricks workspaces and Databricks account network policies
package sra.workspace

import data.sra.lib

databricks_workspaces := lib.resources("azurerm_databricks_workspace")

network_policies := lib.resources("databricks_account_network_policy")

# Serverless workspaces are created through azapi (Microsoft.Databricks/workspaces with computeMode Serverless).
serverless_workspaces := [r |
	some r in lib.resources("azapi_resource")
	startswith(r.change.after.type, "Microsoft.Databricks/workspaces@")
]

all_workspaces := array.concat(databricks_workspaces, serverless_workspaces)

serverless_properties(r) := object.get(r.change.after, ["body", "properties"], {})

# SRA-WS-001: secure cluster connectivity, so cluster nodes get no public IPs.
# METADATA
# title: Blocking SRA workspace rules
# scope: document
# entrypoint: true
deny contains lib.msg(
	"SRA-WS-001", "SC-7", r,
	"secure cluster connectivity must be on (custom_parameters.no_public_ip = true)",
) if {
	some r in databricks_workspaces
	not r.change.after.custom_parameters[0].no_public_ip == true
}

# SRA-WS-002: Premium is required for private link, CMK and the access controls SRA relies on.
deny contains lib.msg("SRA-WS-002", "AC-3", r, $"sku must be premium, got {r.change.after.sku}") if {
	some r in databricks_workspaces
	r.change.after.sku != "premium"
}

# SRA-WS-003: customer-managed keys and double encryption for workspace data at rest.
deny contains lib.msg("SRA-WS-003", "SC-28", r, $"{attr} must be true") if {
	some r in databricks_workspaces
	some attr in ["customer_managed_key_enabled", "infrastructure_encryption_enabled"]
	not r.change.after[attr] == true
}

# SRA-WS-004: the managed services and managed disk CMKs must be set (the key IDs are usually only known at apply).
deny contains lib.msg("SRA-WS-004", "SC-12", r, $"{attr} must be set") if {
	some r in databricks_workspaces
	some attr in ["managed_services_cmk_key_vault_key_id", "managed_disk_cmk_key_vault_key_id"]
	not lib.unknown(r, attr)
	object.get(r.change.after, attr, null) == null
}

# SRA-WS-005: back-end private link only; the workspace must not need the Azure Databricks NSG rules.
deny contains lib.msg(
	"SRA-WS-005", "SC-7", r,
	"network_security_group_rules_required must be NoAzureDatabricksRules (back-end private link)",
) if {
	some r in databricks_workspaces
	r.change.after.network_security_group_rules_required != "NoAzureDatabricksRules"
}

# SRA-WS-006: the workspace root (DBFS) storage account must be behind its firewall and private endpoints.
deny contains lib.msg("SRA-WS-006", "SC-7", r, "default_storage_firewall_enabled must be true") if {
	some r in databricks_workspaces
	not r.change.after.default_storage_firewall_enabled == true
}

# SRA-WS-007: each workspace, classic or serverless, must be bound to an account network policy (serverless egress
# control). Counted per module, because each workspace module binds its own workspace.
deny contains text if {
	some m in {lib.module_of(r) | some r in all_workspaces}
	workspaces := count([r | some r in all_workspaces; lib.module_of(r) == m])
	options := count(lib.resources_in("databricks_workspace_network_option", m))
	options < workspaces
	text := concat(" ", [
		$"SRA-WS-007 [NIST 800-53 SC-7(5)] {m} has {workspaces} workspace(s) but {options}",
		"databricks_workspace_network_option(s): every workspace must be bound to a network policy",
	])
}

# SRA-WS-008: serverless egress must be deny-by-default.
deny contains lib.msg("SRA-WS-008", "SC-7(5)", r, $"egress restriction_mode must be RESTRICTED_ACCESS, got {mode}") if {
	some r in network_policies
	mode := r.change.after.egress.network_access.restriction_mode
	mode != "RESTRICTED_ACCESS"
}

# SRA-WS-011: the serverless workspace must encrypt managed services (notebooks, queries, secrets) with a CMK.
deny contains lib.msg(
	"SRA-WS-011", "SC-12", r,
	"serverless workspace must encrypt managed services with a customer-managed key (properties.encryption)",
) if {
	some r in serverless_workspaces
	not lib.unknown(r, "body")
	key_source := object.get(serverless_properties(r), ["encryption", "entities", "managedServices", "keySource"], "")
	key_source != "Microsoft.Keyvault"
}

# SRA-WS-012: the platform never runs classic compute. Workspaces are serverless-only, and nothing may define a cluster,
# pool, classic job or pipeline cluster, or a subnet delegated to Databricks (which only classic compute uses).
deny contains lib.msg("SRA-WS-012", "CM-7", r, text) if {
	some r in input.resource_changes
	r.mode == "managed"
	r.change.actions != ["delete"]
	text := classic_compute(r)
}

# SRA-WS-009: a restricted egress policy in dry-run mode only logs; it does not block.
# METADATA
# title: SRA workspace warnings
# scope: document
# entrypoint: true
warn contains lib.msg(
	"SRA-WS-009", "SC-7(5)", r,
	$"egress enforcement_mode is {mode}; only ENFORCED blocks traffic",
) if {
	some r in network_policies
	mode := r.change.after.egress.network_access.policy_enforcement.enforcement_mode
	mode != "ENFORCED"
}

# SRA-WS-010: a public front end with no ingress restriction is reachable from any IP (Entra ID sign-in still applies).
warn contains lib.msg(
	"SRA-WS-010", "SC-7", r,
	"front end is public and no network policy restricts ingress; set workspace_ingress_control or front-end private link",
) if {
	some r in databricks_workspaces
	r.change.after.public_network_access_enabled == true
	not any_ingress_restriction
}

warn contains lib.msg(
	"SRA-WS-010", "SC-7", r,
	"front end is public and no network policy restricts ingress; set workspace_ingress_control or front-end private link",
) if {
	some r in serverless_workspaces
	serverless_properties(r).publicNetworkAccess == "Enabled"
	not any_ingress_restriction
}

any_ingress_restriction if {
	some p in network_policies
	p.change.after.ingress != null
}

classic_compute(r) := "azurerm_databricks_workspace can run classic compute; use a serverless workspace (azapi)" if {
	r.type == "azurerm_databricks_workspace"
}

classic_compute(r) := $"workspace computeMode must be Serverless, got {mode}" if {
	r.type == "azapi_resource"
	startswith(r.change.after.type, "Microsoft.Databricks/workspaces@")
	not lib.unknown(r, "body")
	mode := object.get(serverless_properties(r), "computeMode", "Hybrid")
	mode != "Serverless"
}

classic_compute(r) := $"{r.type} is classic compute" if {
	r.type in {"databricks_cluster", "databricks_instance_pool"}
}

classic_compute(r) := "job defines a classic cluster (job_cluster, new_cluster or existing_cluster_id)" if {
	r.type == "databricks_job"
	classic_job(r.change.after)
}

classic_compute(r) := "pipeline must set serverless = true" if {
	r.type == "databricks_pipeline"
	not r.change.after.serverless == true
}

classic_compute(r) := "subnet is delegated to Microsoft.Databricks/workspaces, which only classic compute uses" if {
	r.type == "azurerm_subnet"
	some d in r.change.after.delegation
	some sd in d.service_delegation
	sd.name == "Microsoft.Databricks/workspaces"
}

classic_job(job) if count(object.get(job, "job_cluster", [])) > 0

classic_job(job) if {
	some t in object.get(job, "task", [])
	count(object.get(t, "new_cluster", [])) > 0
}

classic_job(job) if {
	some t in object.get(job, "task", [])
	object.get(t, "existing_cluster_id", null) != null
}
