package sra.workspace_test

import data.sra.fixtures as f
import data.sra.workspace

ws(overrides) := f.change(
	"azurerm_databricks_workspace.this", "azurerm_databricks_workspace",
	object.union(f.workspace, overrides),
)

option := f.change("databricks_workspace_network_option.this", "databricks_workspace_network_option", {})

np(overrides) := f.change(
	"databricks_account_network_policy.p", "databricks_account_network_policy",
	object.union(f.network_policy, overrides),
)

egress(mode, enforcement) := {"egress": {"network_access": {
	"restriction_mode": mode,
	"policy_enforcement": {"enforcement_mode": enforcement},
}}}

test_compliant_workspace_passes if {
	count(workspace.deny) == 0 with input as f.plan([serverless({}), serverless_option, np({})])
	count(workspace.warn) == 0 with input as f.plan([serverless({}), serverless_option, np({})])
}

# A classic workspace with every other setting right still fails, on SRA-WS-012 alone.
test_classic_workspace_fails_only_ws012 if {
	ids := {substring(m, 0, 10) | some m in workspace.deny} with input as f.plan([ws({}), option, np({})])
	ids == {"SRA-WS-012"}
}

test_ws001_public_ip if {
	changes := [ws({"custom_parameters": [{"no_public_ip": false}]}), option]
	f.has(workspace.deny, "SRA-WS-001") with input as f.plan(changes)
}

test_ws002_standard_sku if {
	f.has(workspace.deny, "SRA-WS-002") with input as f.plan([ws({"sku": "standard"}), option])
}

test_ws003_no_cmk if {
	f.has(workspace.deny, "SRA-WS-003") with input as f.plan([ws({"customer_managed_key_enabled": false}), option])
}

test_ws004_missing_key if {
	f.has(workspace.deny, "SRA-WS-004") with input as f.plan([ws({"managed_disk_cmk_key_vault_key_id": null}), option])
}

test_ws004_key_known_only_at_apply_passes if {
	attr := "managed_disk_cmk_key_vault_key_id"
	r := f.change_in(
		"", "azurerm_databricks_workspace.this", "azurerm_databricks_workspace",
		object.union(f.workspace, {attr: null}), {attr: true},
	)
	not f.has(workspace.deny, "SRA-WS-004") with input as f.plan([r, option])
}

test_ws005_public_back_end if {
	changes := [ws({"network_security_group_rules_required": "AllRules"}), option]
	f.has(workspace.deny, "SRA-WS-005") with input as f.plan(changes)
}

test_ws006_dbfs_firewall_off if {
	changes := [ws({"default_storage_firewall_enabled": false}), option]
	f.has(workspace.deny, "SRA-WS-006") with input as f.plan(changes)
}

test_ws007_no_network_option if f.has(workspace.deny, "SRA-WS-007") with input as f.plan([ws({})])

test_ws008_full_egress if {
	f.has(workspace.deny, "SRA-WS-008") with input as f.plan([np(egress("FULL_ACCESS", "ENFORCED"))])
}

test_ws009_dry_run if {
	f.has(workspace.warn, "SRA-WS-009") with input as f.plan([np(egress("RESTRICTED_ACCESS", "DRY_RUN"))])
}

test_ws010_public_front_end_without_ingress if {
	changes := [ws({"public_network_access_enabled": true}), option, np({})]
	f.has(workspace.warn, "SRA-WS-010") with input as f.plan(changes)
}

test_ws010_public_front_end_with_ingress_passes if {
	changes := [ws({"public_network_access_enabled": true}), option, np({"ingress": {"public_access": {}}})]
	not f.has(workspace.warn, "SRA-WS-010") with input as f.plan(changes)
}

test_deleted_resources_ignored if {
	r := json.patch(ws({"sku": "standard"}), [{"op": "replace", "path": "/change/actions", "value": ["delete"]}])
	not f.has(workspace.deny, "SRA-WS-002") with input as f.plan([r])
}

serverless(properties) := f.change_in(
	"module.serverless_workspace[0]", "module.serverless_workspace[0].azapi_resource.this", "azapi_resource",
	{
		"type": "Microsoft.Databricks/workspaces@2026-01-01",
		"body": {"sku": {"name": "premium"}, "properties": object.union(f.serverless_workspace_properties, properties)},
	},
	{},
)

serverless_option := f.change_in(
	"module.serverless_workspace[0]", "module.serverless_workspace[0].databricks_workspace_network_option.this",
	"databricks_workspace_network_option", {}, {},
)

test_ws007_serverless_unbound if {
	# The classic workspace's binding in the root module does not cover the serverless workspace.
	f.has(workspace.deny, "SRA-WS-007") with input as f.plan([ws({}), option, serverless({})])
}

test_ws007_serverless_bound_passes if {
	not f.has(workspace.deny, "SRA-WS-007") with input as f.plan([serverless({}), serverless_option])
}

test_ws011_serverless_without_cmk if {
	f.has(workspace.deny, "SRA-WS-011") with input as f.plan([serverless({"encryption": null}), serverless_option])
}

test_ws011_serverless_with_cmk_passes if {
	not f.has(workspace.deny, "SRA-WS-011") with input as f.plan([serverless({}), serverless_option])
}

test_ws010_serverless_public_front_end if {
	changes := [serverless({"publicNetworkAccess": "Enabled"}), serverless_option]
	f.has(workspace.warn, "SRA-WS-010") with input as f.plan(changes)
}

test_ws010_serverless_private_front_end_passes if {
	not f.has(workspace.warn, "SRA-WS-010") with input as f.plan([serverless({}), serverless_option])
}

test_ws012_classic_workspace_denied if {
	ws := f.change("azurerm_databricks_workspace.w", "azurerm_databricks_workspace", f.workspace)
	f.has(workspace.deny, "SRA-WS-012") with input as f.plan([ws])
}

test_ws012_hybrid_compute_mode_denied if {
	props := object.union(f.serverless_workspace_properties, {"computeMode": "Hybrid"})
	ws := f.change("azapi_resource.w", "azapi_resource", {
		"type": "Microsoft.Databricks/workspaces@2026-01-01",
		"body": {"properties": props},
	})
	f.has(workspace.deny, "SRA-WS-012") with input as f.plan([ws])
}

test_ws012_serverless_workspace_passes if {
	ws := f.change("azapi_resource.w", "azapi_resource", {
		"type": "Microsoft.Databricks/workspaces@2026-01-01",
		"body": {"properties": f.serverless_workspace_properties},
	})
	not f.has(workspace.deny, "SRA-WS-012") with input as f.plan([ws])
}

test_ws012_cluster_and_pool_denied if {
	every type in ["databricks_cluster", "databricks_instance_pool"] {
		f.has(workspace.deny, "SRA-WS-012") with input as f.plan([f.change($"{type}.c", type, {})])
	}
}

test_ws012_classic_job_denied if {
	job := f.change("databricks_job.j", "databricks_job", {"task": [{"new_cluster": [{"num_workers": 1}]}]})
	f.has(workspace.deny, "SRA-WS-012") with input as f.plan([job])
}

test_ws012_serverless_job_passes if {
	job := f.change("databricks_job.j", "databricks_job", {"task": [{"environment_key": "default"}]})
	not f.has(workspace.deny, "SRA-WS-012") with input as f.plan([job])
}

test_ws012_classic_pipeline_denied if {
	p := f.change("databricks_pipeline.p", "databricks_pipeline", {"serverless": false})
	f.has(workspace.deny, "SRA-WS-012") with input as f.plan([p])
}

test_ws012_delegated_subnet_denied if {
	subnet := f.change("azurerm_subnet.s", "azurerm_subnet", {"delegation": [
		{"service_delegation": [{"name": "Microsoft.Databricks/workspaces"}]},
	]})
	f.has(workspace.deny, "SRA-WS-012") with input as f.plan([subnet])
}

test_ws012_deleted_cluster_passes if {
	deleted := {"change": {"actions": ["delete"], "after": null}}
	c := object.union(f.change("databricks_cluster.c", "databricks_cluster", {}), deleted)
	not f.has(workspace.deny, "SRA-WS-012") with input as f.plan([c])
}
