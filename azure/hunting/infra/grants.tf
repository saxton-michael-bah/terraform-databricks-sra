# Unity Catalog grants. databricks_grants is authoritative: any grant on these securables that is not listed here is
# removed on the next apply, so ad-hoc grants cannot accumulate.
#
# Fail closed: analysts (pods) can read only the analyst schema. The pipeline schemas are readable by the platform
# service principal and the fleet group only, so a table the pipeline adds is invisible to analysts until this stack
# publishes a filtered view of it.

locals {
  platform_sp = databricks_service_principal.platform.application_id
  test_sp     = databricks_service_principal.isolation_test.application_id
  pod_names   = values(local.pod_groups)

  # Privileges the pipeline's service principal needs to create and maintain tables in a schema.
  platform_schema_privileges = ["USE_SCHEMA", "SELECT", "MODIFY", "CREATE_TABLE", "CREATE_MATERIALIZED_VIEW", "REFRESH"]

  pipeline_schemas = ["raw", "silver", "detections", "intel"]
}

resource "databricks_grants" "catalog" {
  provider = databricks.workspace
  catalog  = module.hunt_catalog.catalog_name

  grant {
    principal  = var.admins_group_name
    privileges = ["ALL_PRIVILEGES", "MANAGE"]
  }
  grant {
    principal  = local.platform_sp
    privileges = ["USE_CATALOG"]
  }
  grant {
    principal  = var.fleet_group_name
    privileges = ["USE_CATALOG"]
  }
  dynamic "grant" {
    for_each = local.pod_names
    content {
      principal  = grant.value
      privileges = ["USE_CATALOG"]
    }
  }

  depends_on = [databricks_mws_permission_assignment.users, databricks_mws_permission_assignment.admins]
}

# Registry volume: the pipeline reads it. Nobody else needs the control schema; the analyst views read the mapping
# with the view owner's rights. READ_VOLUME is granted on the registry volume itself rather than the schema, so the
# pipeline cannot read any other volume later added to the control schema.
resource "databricks_grants" "control" {
  provider = databricks.workspace
  schema   = databricks_schema.this["control"].id

  grant {
    principal  = local.platform_sp
    privileges = ["USE_SCHEMA"]
  }

  depends_on = [databricks_grants.catalog]
}

resource "databricks_grants" "config_volume" {
  provider = databricks.workspace
  volume   = databricks_volume.config.id

  grant {
    principal  = local.platform_sp
    privileges = ["READ_VOLUME"]
  }

  depends_on = [databricks_grants.control]
}

resource "databricks_grants" "pipeline" {
  provider = databricks.workspace
  for_each = toset(local.pipeline_schemas)
  schema   = databricks_schema.this[each.key].id

  grant {
    principal  = local.platform_sp
    privileges = local.platform_schema_privileges
  }
  grant {
    principal  = var.fleet_group_name
    privileges = ["USE_SCHEMA", "SELECT"]
  }

  depends_on = [databricks_grants.catalog]
}

# The test principal can read its script and nothing else here; the canary source is read through the canary view.
resource "databricks_grants" "enforcement" {
  provider = databricks.workspace
  schema   = databricks_schema.this["enforcement"].id

  grant {
    principal  = local.test_sp
    privileges = ["USE_SCHEMA"]
  }

  depends_on = [databricks_grants.catalog]
}

resource "databricks_grants" "enforcement_volume" {
  provider = databricks.workspace
  volume   = databricks_volume.enforcement.id

  grant {
    principal  = local.test_sp
    privileges = ["READ_VOLUME"]
  }

  depends_on = [databricks_grants.enforcement]
}

resource "databricks_grants" "analyst" {
  provider = databricks.workspace
  schema   = databricks_schema.this["analyst"].id

  grant {
    principal  = var.fleet_group_name
    privileges = ["USE_SCHEMA", "SELECT"]
  }
  dynamic "grant" {
    for_each = local.pod_names
    content {
      principal  = grant.value
      privileges = ["USE_SCHEMA", "SELECT"]
    }
  }

  depends_on = [databricks_grants.catalog]
}
