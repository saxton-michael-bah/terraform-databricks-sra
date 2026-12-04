# ---------------
# Account groups
# ---------------
# Membership is managed outside Terraform (SCIM from Entra ID or the account console). For just-in-time access, manage
# hunt-fleet and hunt-platform-admins membership through Entra Privileged Identity Management for Groups.
resource "databricks_group" "pods" {
  provider = databricks.account
  for_each = local.pod_groups

  display_name = each.value
}

# The fleet, admin and pod groups grant different tenant visibility, so their names must differ: a shared name would
# put the same account group in two roles.
resource "databricks_group" "fleet" {
  provider     = databricks.account
  display_name = var.fleet_group_name

  lifecycle {
    precondition {
      condition     = var.fleet_group_name != var.admins_group_name && !contains(values(local.pod_groups), var.fleet_group_name)
      error_message = "fleet_group_name must differ from admins_group_name and from every pod group name (hunt-pod-<key>)."
    }
  }
}

resource "databricks_group" "admins" {
  provider     = databricks.account
  display_name = var.admins_group_name

  lifecycle {
    precondition {
      condition     = !contains(values(local.pod_groups), var.admins_group_name)
      error_message = "admins_group_name must differ from every pod group name (hunt-pod-<key>)."
    }
  }
}

# ---------------
# Service principals
# ---------------
# hunt-platform runs the ingestion pipeline and the governance job, owns the tables they create, and sees all tenants.
resource "databricks_service_principal" "platform" {
  provider     = databricks.account
  display_name = "hunt-platform"
}

# hunt-isolation-test runs the isolation test. It is the only member of the isolation-test pod, so it must see the test
# tenant's rows and nothing else.
resource "databricks_service_principal" "isolation_test" {
  provider     = databricks.account
  display_name = "hunt-isolation-test"
}

resource "databricks_group_member" "platform_fleet" {
  provider  = databricks.account
  group_id  = databricks_group.fleet.id
  member_id = databricks_service_principal.platform.id
}

resource "databricks_group_member" "isolation_test_pod" {
  provider  = databricks.account
  group_id  = databricks_group.pods[local.isolation_test_pod].id
  member_id = databricks_service_principal.isolation_test.id
}

# ---------------
# Workspace access
# ---------------
locals {
  workspace_principals = merge(
    { for k, g in databricks_group.pods : "pod-${k}" => g.id },
    {
      fleet          = databricks_group.fleet.id
      platform       = databricks_service_principal.platform.id
      isolation_test = databricks_service_principal.isolation_test.id
    },
  )
}

resource "databricks_mws_permission_assignment" "users" {
  provider = databricks.account
  for_each = local.workspace_principals

  workspace_id = local.platform.workspace_id
  principal_id = each.value
  permissions  = ["USER"]
}

resource "databricks_mws_permission_assignment" "admins" {
  provider = databricks.account

  workspace_id = local.platform.workspace_id
  principal_id = databricks_group.admins.id
  permissions  = ["ADMIN"]
}
