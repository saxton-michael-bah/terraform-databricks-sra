# Terraform Documentation: https://registry.terraform.io/providers/databricks/databricks/latest/docs/resources/automatic_cluster_update_workspace_setting

resource "databricks_automatic_cluster_update_workspace_setting" "this" {
  automatic_cluster_update_workspace {
    enabled = true

    maintenance_window {
      week_day_based_schedule {
        day_of_week = var.maintenance_window.day_of_week
        frequency   = var.maintenance_window.frequency
        window_start_time {
          hours   = var.maintenance_window.start_hour
          minutes = var.maintenance_window.start_minute
        }
      }
    }
  }
}
