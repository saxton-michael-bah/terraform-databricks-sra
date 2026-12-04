# ---------------
# Serverless only
# ---------------
# Hunting runs only on serverless compute: the analyst warehouse, the isolation test job and the pipeline bundle.
# Classic compute would leave through a different egress path (the SRA firewall) and is not allowed for any hunting
# principal. A principal can start classic compute through an entitlement (its own or one inherited from a group, such
# as the workspace users group), through CAN_USE on a cluster policy, or by attaching to a cluster or pool it can see.
#
# - Entitlements set here are authoritative for each hunting principal: no cluster or pool creation.
# - The plan fails if the workspace users group, which every hunting principal belongs to, can create clusters or pools.
# - This stack creates no cluster policies, clusters or pools, and grants none.
# - The isolation test fails if its principal can create or use classic compute by any of those routes, which also
#   catches entitlements or policy permissions granted by hand after this apply.

locals {
  # Hunting principals whose workspace entitlements this stack sets.
  serverless_principals = merge(
    { for k, g in databricks_group.pods : "pod-${k}" => { group_id = g.id, sp_id = null } },
    {
      fleet          = { group_id = databricks_group.fleet.id, sp_id = null }
      platform       = { group_id = null, sp_id = databricks_service_principal.platform.id }
      isolation_test = { group_id = null, sp_id = databricks_service_principal.isolation_test.id }
    },
  )
}

data "databricks_group" "workspace_users" {
  provider     = databricks.workspace
  display_name = "users"
}

resource "databricks_entitlements" "serverless_only" {
  provider = databricks.workspace
  for_each = local.serverless_principals

  group_id             = each.value.group_id
  service_principal_id = each.value.sp_id

  workspace_access           = true
  databricks_sql_access      = true
  allow_cluster_create       = false
  allow_instance_pool_create = false

  lifecycle {
    precondition {
      # The provider leaves an entitlement the group does not have as null, so treat null as false.
      condition     = !coalesce(data.databricks_group.workspace_users.allow_cluster_create, false) && !coalesce(data.databricks_group.workspace_users.allow_instance_pool_create, false)
      error_message = "The workspace users group can create clusters or instance pools, so every hunting principal inherits classic compute. Remove those entitlements from the users group."
    }
  }

  depends_on = [databricks_mws_permission_assignment.users]
}
