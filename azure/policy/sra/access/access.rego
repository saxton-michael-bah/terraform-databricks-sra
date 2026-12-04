# METADATA
# title: Databricks access controls (Unity Catalog grants, secrets, permissions, admin and compute settings)
# description: Used by both stacks; the hunting stack (azure/hunting/infra) relies on these for tenant isolation.
package sra.access

import data.sra.lib

# Principals that mean "everyone": a grant to them removes any per-tenant or per-role boundary.
broad_principals := {"account users", "users", "All Users", "all users"}

# SRA-ACC-001: no Unity Catalog privilege for everyone; isolation depends on per-group grants.
# METADATA
# title: Blocking SRA access rules
# scope: document
# entrypoint: true
deny contains lib.msg("SRA-ACC-001", "AC-6", r, $"grants {privileges} to {g.principal}, which is every user") if {
	some r in lib.resources("databricks_grants")
	some g in r.change.after.grant
	g.principal in broad_principals
	privileges := concat(",", g.privileges)
}

# SRA-ACC-002: secret scopes hold credentials (the ingest app's secret, SAT's account-admin secret).
deny contains lib.msg("SRA-ACC-002", "AC-6", r, $"secret ACL gives {r.change.after.principal} access") if {
	some r in lib.resources("databricks_secret_acl")
	r.change.after.principal in broad_principals
}

# SRA-ACC-003: everyone must not manage or run jobs, warehouses or other workspace objects.
deny contains lib.msg("SRA-ACC-003", "AC-6", r, $"gives {ac.group_name} {ac.permission_level}") if {
	some r in lib.resources("databricks_permissions")
	some ac in r.change.after.access_control
	ac.group_name in broad_principals
	ac.permission_level in {"CAN_MANAGE", "CAN_MANAGE_RUN", "IS_OWNER"}
}

# SRA-ACC-004: workspace admins must not mint tokens for, or run jobs as, service principals they do not hold.
deny contains lib.msg("SRA-ACC-004", "AC-6(5)", r, $"restrict_workspace_admins status is {status}") if {
	some r in lib.resources("databricks_restrict_workspace_admins_setting")
	status := r.change.after.restrict_workspace_admins[0].status
	status != "RESTRICT_TOKENS_AND_JOB_RUN_AS"
}

# SRA-ACC-005: principals managed as serverless-only must not get classic compute (its egress is the firewall's).
deny contains lib.msg("SRA-ACC-005", "AC-6", r, $"{attr} must be false") if {
	some r in lib.resources("databricks_entitlements")
	some attr in ["allow_cluster_create", "allow_instance_pool_create"]
	r.change.after[attr] == true
}

# SRA-ACC-006: the Personal Compute policy must not be on for every user in every workspace.
deny contains lib.msg("SRA-ACC-006", "AC-6", r, "personal_compute must be DELEGATE, not ON") if {
	some r in lib.resources("databricks_account_setting_v2")
	r.change.after.personal_compute.value == "ON"
}
