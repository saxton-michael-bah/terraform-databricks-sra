# Sends every log category and metric of each target resource to a Log Analytics workspace. Categories are discovered
# per resource, so the module works for any resource type that supports diagnostic settings. Resources that support
# category groups use "allLogs", which also picks up categories Azure adds later.
data "azurerm_monitor_diagnostic_categories" "this" {
  for_each = var.targets

  resource_id = each.value.resource_id
}

resource "azurerm_monitor_diagnostic_setting" "this" {
  for_each = var.targets

  name                           = var.name
  target_resource_id             = each.value.resource_id
  log_analytics_workspace_id     = var.log_analytics_workspace_id
  log_analytics_destination_type = each.value.destination_type

  dynamic "enabled_log" {
    for_each = contains(data.azurerm_monitor_diagnostic_categories.this[each.key].log_category_groups, "allLogs") ? ["allLogs"] : []
    content {
      category_group = enabled_log.value
    }
  }

  dynamic "enabled_log" {
    for_each = contains(data.azurerm_monitor_diagnostic_categories.this[each.key].log_category_groups, "allLogs") ? [] : data.azurerm_monitor_diagnostic_categories.this[each.key].log_category_types
    content {
      category = enabled_log.value
    }
  }

  dynamic "enabled_metric" {
    for_each = data.azurerm_monitor_diagnostic_categories.this[each.key].metrics
    content {
      category = enabled_metric.value
    }
  }
}
