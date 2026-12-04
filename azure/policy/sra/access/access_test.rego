package sra.access_test

import data.sra.access
import data.sra.fixtures as f

grants(principal) := f.change("databricks_grants.g", "databricks_grants", {"grant": [
	{"principal": principal, "privileges": ["USE_CATALOG", "SELECT"]},
]})

test_acc001_grant_to_account_users if {
	f.has(access.deny, "SRA-ACC-001") with input as f.plan([grants("account users")])
}

test_acc001_grant_to_pod_group_passes if {
	not f.has(access.deny, "SRA-ACC-001") with input as f.plan([grants("hunt-pod-a")])
}

test_acc002_secret_acl_to_users if {
	acl := f.change("databricks_secret_acl.a", "databricks_secret_acl", {"principal": "users", "permission": "READ"})
	f.has(access.deny, "SRA-ACC-002") with input as f.plan([acl])
}

test_acc002_secret_acl_to_sp_passes if {
	acl := f.change("databricks_secret_acl.a", "databricks_secret_acl", {"principal": "app-id", "permission": "READ"})
	not f.has(access.deny, "SRA-ACC-002") with input as f.plan([acl])
}

permissions(group, level) := f.change("databricks_permissions.p", "databricks_permissions", {"access_control": [
	{"group_name": group, "permission_level": level},
]})

test_acc003_users_manage_job if {
	f.has(access.deny, "SRA-ACC-003") with input as f.plan([permissions("users", "CAN_MANAGE")])
}

test_acc003_admins_manage_job_passes if {
	not f.has(access.deny, "SRA-ACC-003") with input as f.plan([permissions("hunt-platform-admins", "CAN_MANAGE")])
}

restrict(status) := f.change(
	"databricks_restrict_workspace_admins_setting.r", "databricks_restrict_workspace_admins_setting",
	{"restrict_workspace_admins": [{"status": status}]},
)

test_acc004_admins_unrestricted if f.has(access.deny, "SRA-ACC-004") with input as f.plan([restrict("ALLOW_ALL")])

test_acc004_admins_restricted_passes if {
	not f.has(access.deny, "SRA-ACC-004") with input as f.plan([restrict("RESTRICT_TOKENS_AND_JOB_RUN_AS")])
}

test_acc005_cluster_create_entitlement if {
	e := f.change("databricks_entitlements.e", "databricks_entitlements", {"allow_cluster_create": true})
	f.has(access.deny, "SRA-ACC-005") with input as f.plan([e])
}

test_acc005_serverless_only_passes if {
	e := f.change("databricks_entitlements.e", "databricks_entitlements", {
		"allow_cluster_create": false,
		"allow_instance_pool_create": false,
	})
	not f.has(access.deny, "SRA-ACC-005") with input as f.plan([e])
}

setting(value) := f.change(
	"databricks_account_setting_v2.p", "databricks_account_setting_v2",
	{"name": "personal_compute", "personal_compute": {"value": value}},
)

test_acc006_personal_compute_on if f.has(access.deny, "SRA-ACC-006") with input as f.plan([setting("ON")])

test_acc006_personal_compute_delegate_passes if {
	not f.has(access.deny, "SRA-ACC-006") with input as f.plan([setting("DELEGATE")])
}
