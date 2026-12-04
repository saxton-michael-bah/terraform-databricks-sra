# ---------------
# Tenant isolation enforcement
# ---------------
# Analysts read only views in the analyst schema. Each tenant-scoped view returns the rows of the pipeline table whose
# tenant_id is assigned to a pod the reader belongs to (or every row for the fleet group). The view is evaluated as
# the querying user (is_account_group_member), while the source table and mapping are read with the view owner's
# rights, so analysts never need access to either.
#
# The pod-to-tenant mapping is itself a view generated from var.tenants, so assigning a tenant to a pod, moving it, or
# removing it is a reviewed Terraform change, recorded in Unity Catalog's audit log when applied.

locals {
  catalog = module.hunt_catalog.catalog_name

  # Every tenant (enabled or not: analysts keep access to a paused customer's history) plus the two isolation-test
  # tenants.
  pod_tenant_rows = concat(
    [for k, t in var.tenants : { group = local.pod_groups[t.pod], tenant = k }],
    [
      { group = local.pod_groups[local.isolation_test_pod], tenant = local.isolation_test_tenant },
      { group = local.pod_groups[local.isolation_other_pod], tenant = local.isolation_other_tenant },
    ],
  )

  tenant_filter = <<-SQL
    is_account_group_member('${var.fleet_group_name}')
    OR EXISTS (
      SELECT 1 FROM `${local.catalog}`.`control`.`pod_tenants` m
      WHERE m.tenant_id = src.tenant_id AND is_account_group_member(m.group_name)
    )
  SQL
}

# Serverless SQL warehouse for analysts' queries and for Terraform to publish the views.
resource "databricks_sql_endpoint" "hunt" {
  provider = databricks.workspace

  name                      = "hunt-analysts"
  cluster_size              = var.warehouse_size
  warehouse_type            = "PRO"
  enable_serverless_compute = true
  auto_stop_mins            = 10
  max_num_clusters          = 4
}

resource "databricks_permissions" "warehouse" {
  provider        = databricks.workspace
  sql_endpoint_id = databricks_sql_endpoint.hunt.id

  access_control {
    group_name       = var.admins_group_name
    permission_level = "CAN_MANAGE"
  }
  access_control {
    group_name       = var.fleet_group_name
    permission_level = "CAN_USE"
  }
  dynamic "access_control" {
    for_each = local.pod_names
    content {
      group_name       = access_control.value
      permission_level = "CAN_USE"
    }
  }

  depends_on = [databricks_mws_permission_assignment.users, databricks_mws_permission_assignment.admins]
}

resource "databricks_sql_table" "pod_tenants" {
  provider = databricks.workspace

  catalog_name = local.catalog
  schema_name  = databricks_schema.this["control"].name
  name         = "pod_tenants"
  table_type   = "VIEW"
  warehouse_id = databricks_sql_endpoint.hunt.id
  comment      = "Which analyst pod group may see which tenant. Generated from var.tenants by the enforcement stack; do not edit."

  view_definition = <<-SQL
    SELECT group_name, tenant_id FROM VALUES
    ${join(",\n", [for r in local.pod_tenant_rows : "('${r.group}', '${r.tenant}')"])}
    AS t(group_name, tenant_id)
  SQL
}

resource "databricks_sql_table" "analyst_view" {
  provider = databricks.workspace
  for_each = var.analyst_views

  catalog_name = local.catalog
  schema_name  = databricks_schema.this["analyst"].name
  name         = each.key
  table_type   = "VIEW"
  warehouse_id = databricks_sql_endpoint.hunt.id
  comment = trimspace(join(" ", [
    each.value.comment,
    each.value.tenant_scoped ? "Filtered to the reader's tenants." : "Cross-tenant intelligence; contains no tenant data.",
  ]))

  view_definition = each.value.tenant_scoped ? join("\n", [
    "SELECT src.* FROM `${local.catalog}`.`${split(".", each.value.source)[0]}`.`${split(".", each.value.source)[1]}` src",
    "WHERE ${local.tenant_filter}",
    ]) : (
    "SELECT * FROM `${local.catalog}`.`${split(".", each.value.source)[0]}`.`${split(".", each.value.source)[1]}`"
  )

  depends_on = [databricks_sql_table.pod_tenants]
}

# ---------------
# Isolation test
# ---------------
# Runs hourly as hunt-isolation-test, the only member of the isolation-test pod, which may see only the
# zz_isolation_test tenant. A second sentinel tenant, zz_isolation_other, belongs to a pod with no members. The test
# fails if the test principal:
#   - does not see exactly the zz_isolation_test row of the canary view (so the filter is evaluated, not vacuous),
#   - sees another tenant's row through any analyst view, or tenant_id through an unfiltered view,
#   - finds anything in the analyst schema that this stack did not publish, or
#   - holds any privilege on, or can see any object in, a pipeline or control schema, or
#   - can create or use classic compute (compute.tf).
#
# The script lives in a Unity Catalog volume rather than the workspace tree: every workspace user can edit
# /Workspace/Shared, and the job runs as a service principal. Only admins can write to the volume.

resource "databricks_volume" "enforcement" {
  provider = databricks.workspace

  catalog_name = local.catalog
  schema_name  = databricks_schema.this["enforcement"].name
  name         = "scripts"
  volume_type  = "MANAGED"
  comment      = "Enforcement scripts run by the isolation test job. Written only by the enforcement stack."
}

resource "databricks_file" "isolation_test" {
  provider = databricks.workspace

  path   = "${databricks_volume.enforcement.volume_path}/isolation_test.py"
  source = "${path.module}/scripts/isolation_test.py"
}

# Canary data: one row for the test tenant and one for the sentinel tenant, filtered exactly like the real views.
resource "databricks_sql_table" "canary_source" {
  provider = databricks.workspace

  catalog_name = local.catalog
  schema_name  = databricks_schema.this["enforcement"].name
  name         = "canary_source"
  table_type   = "VIEW"
  warehouse_id = databricks_sql_endpoint.hunt.id
  comment      = "Isolation test canary rows."

  view_definition = <<-SQL
    SELECT tenant_id FROM VALUES ('${local.isolation_test_tenant}'), ('${local.isolation_other_tenant}') AS t(tenant_id)
  SQL
}

resource "databricks_sql_table" "canary" {
  provider = databricks.workspace

  catalog_name = local.catalog
  schema_name  = databricks_schema.this["analyst"].name
  name         = local.canary_view
  table_type   = "VIEW"
  warehouse_id = databricks_sql_endpoint.hunt.id
  comment      = "Isolation test canary, filtered with the same predicate as every tenant-scoped analyst view."

  view_definition = join("\n", [
    "SELECT src.* FROM `${local.catalog}`.`enforcement`.`canary_source` src",
    "WHERE ${local.tenant_filter}",
  ])

  depends_on = [databricks_sql_table.pod_tenants]
}

resource "databricks_job" "isolation_test" {
  provider = databricks.workspace

  name                = "hunt-isolation-test"
  max_concurrent_runs = 1

  # Serverless (no cluster on the task). STANDARD: hourly check, nobody waits on it, and a start within minutes
  # still lands well inside the hour.
  performance_target = "STANDARD"

  run_as {
    service_principal_name = local.test_sp
  }

  schedule {
    quartz_cron_expression = "0 45 * * * ?"
    timezone_id            = "UTC"
  }

  email_notifications {
    on_failure                             = var.alert_email_addresses
    on_duration_warning_threshold_exceeded = var.alert_email_addresses
  }

  health {
    rules {
      metric = "RUN_DURATION_SECONDS"
      op     = "GREATER_THAN"
      value  = 1800
    }
  }

  environment {
    environment_key = "default"
    spec {
      environment_version = "5"
    }
  }

  task {
    task_key        = "isolation_test"
    environment_key = "default"
    spark_python_task {
      python_file = databricks_file.isolation_test.path
      parameters = [
        "--catalog", local.catalog,
        "--test-tenant", local.isolation_test_tenant,
        "--canary-view", local.canary_view,
        "--tenant-views", join(",", [for k, v in var.analyst_views : k if v.tenant_scoped]),
        "--shared-views", join(",", [for k, v in var.analyst_views : k if !v.tenant_scoped]),
        "--denied-schemas", join(",", concat(local.pipeline_schemas, ["control"])),
        "--require-serverless-only",
      ]
    }
  }

  depends_on = [databricks_grants.analyst, databricks_grants.enforcement, databricks_grants.enforcement_volume, databricks_entitlements.serverless_only]
}

resource "databricks_permissions" "isolation_test_job" {
  provider = databricks.workspace
  job_id   = databricks_job.isolation_test.id

  access_control {
    group_name       = var.admins_group_name
    permission_level = "CAN_MANAGE"
  }
}
