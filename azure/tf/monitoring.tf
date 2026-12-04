# ---------------
# Monitoring, alerting and protection
# ---------------
# Virtual network flow logs (NIST 800-53 AU-12, SI-4), security alerts (SI-4, IR-6), CanNotDelete locks (CM-5, CP-9)
# and an optional subscription baseline (AU-2, RA-5, CA-7). Logs go to the workspace set up in diagnostics.tf.

locals {
  subscription_resource_id = "/subscriptions/${data.azurerm_client_config.current.subscription_id}"

  # Resource group for subscription-agnostic monitoring resources (action group, alerts, a created Network Watcher).
  monitoring_resource_group_name = var.create_hub ? azurerm_resource_group.hub[0].name : local.resource_group_name
  monitoring_resource_suffix     = var.create_hub ? var.hub_resource_suffix : var.resource_suffix

  # ---- Flow logs ----
  flow_log_storage_account_id = var.create_hub ? module.hub[0].flow_log_storage_account_id : var.existing_flow_log_storage_account_id
  flow_logs_enabled           = var.flow_logs.enabled && (var.create_hub || var.existing_flow_log_storage_account_id != null)
  traffic_analytics_enabled   = local.flow_logs_enabled && var.flow_logs.traffic_analytics_enabled && local.diagnostics_enabled

  flow_log_vnets = local.flow_logs_enabled ? merge(
    var.create_hub ? { hub = module.hub[0].vnet_id } : {},
    var.workspace_vnet != null ? { spoke = module.spoke_network[0].vnet_id } : {},
  ) : {}

  network_watcher_name           = coalesce(var.flow_logs.network_watcher.name, "NetworkWatcher_${var.location}")
  network_watcher_resource_group = var.flow_logs.network_watcher.create ? local.monitoring_resource_group_name : var.flow_logs.network_watcher.resource_group_name

  # Traffic Analytics needs the workspace GUID and region as well as its resource ID.
  log_analytics_workspace = local.traffic_analytics_enabled ? (
    local.create_log_analytics ? {
      workspace_id = azurerm_log_analytics_workspace.hub[0].workspace_id
      location     = azurerm_log_analytics_workspace.hub[0].location
      } : {
      workspace_id = data.azurerm_log_analytics_workspace.existing[0].workspace_id
      location     = data.azurerm_log_analytics_workspace.existing[0].location
    }
  ) : null

  # ---- Alerts ----
  alerts_enabled = length(var.alert_email_addresses) > 0

  # Log search alerts on the hub's security logs. The tables are created when the first record arrives, so query
  # validation is skipped at creation.
  log_alerts = local.alerts_enabled && var.create_hub && local.diagnostics_enabled ? merge(
    {
      firewall-threat-intel = {
        description = "Azure Firewall matched traffic to or from a known-malicious IP address or domain (threat intelligence)."
        severity    = 1
        query       = "AZFWThreatIntel"
      }
    },
    var.hub_firewall_sku == "Premium" ? {
      firewall-idps = {
        description = "Azure Firewall IDPS matched an intrusion signature."
        severity    = 1
        query       = "AZFWIdpsSignature"
      }
    } : {},
    var.cmk_enabled ? {
      # 403 only: Key Vault answers every client's first, unauthenticated request with 401 as part of the auth handshake.
      key-vault-access-denied = {
        description = "A caller was denied access to the customer-managed key vault (HTTP 403)."
        severity    = 2
        query       = "AzureDiagnostics | where ResourceProvider == \"MICROSOFT.KEYVAULT\" | where httpStatusCode_d == 403"
      }
    } : {},
  ) : {}

  # Activity log alerts on the SRA resource groups. These read the platform Activity Log directly, so they work with or
  # without the subscription baseline.
  activity_alert_scopes = concat(
    var.create_hub ? [azurerm_resource_group.hub[0].id] : [],
    ["${local.subscription_resource_id}/resourceGroups/${local.resource_group_name}"],
  )
  activity_alerts = local.alerts_enabled ? {
    key-vault-deleted          = "Microsoft.KeyVault/vaults/delete"
    firewall-deleted           = "Microsoft.Network/azureFirewalls/delete"
    firewall-policy-deleted    = "Microsoft.Network/firewallPolicies/delete"
    firewall-rules-changed     = "Microsoft.Network/firewallPolicies/ruleCollectionGroups/write"
    firewall-rules-deleted     = "Microsoft.Network/firewallPolicies/ruleCollectionGroups/delete"
    nsg-rule-changed           = "Microsoft.Network/networkSecurityGroups/securityRules/write"
    nsg-rule-deleted           = "Microsoft.Network/networkSecurityGroups/securityRules/delete"
    resource-lock-deleted      = "Microsoft.Authorization/locks/delete"
    diagnostic-setting-deleted = "Microsoft.Insights/diagnosticSettings/delete"
    storage-account-changed    = "Microsoft.Storage/storageAccounts/write"
  } : {}

  # ---- Locks ----
  lock_targets = var.resource_locks_enabled ? merge(
    var.create_hub ? {
      hub_firewall        = module.hub[0].firewall_id
      hub_firewall_policy = module.hub[0].firewall_policy_id
    } : {},
    var.create_hub && var.cmk_enabled ? { hub_key_vault = module.hub[0].key_vault_id } : {},
    var.create_hub && var.flow_logs.enabled ? { hub_flow_log_storage = module.hub[0].flow_log_storage_account_id } : {},
    length(module.hub_catalog) > 0 ? { hub_uc_storage = module.hub_catalog[0].storage_account_id } : {},
    local.create_log_analytics ? { hub_log_analytics = azurerm_log_analytics_workspace.hub[0].id } : {},
    { spoke_uc_storage = module.spoke_catalog.storage_account_id },
  ) : {}
}

# ---------------
# Flow logs
# ---------------
data "azurerm_log_analytics_workspace" "existing" {
  count = local.traffic_analytics_enabled && !local.create_log_analytics ? 1 : 0

  name                = provider::azurerm::parse_resource_id(var.existing_log_analytics_workspace_id)["resource_name"]
  resource_group_name = provider::azurerm::parse_resource_id(var.existing_log_analytics_workspace_id)["resource_group_name"]
}

resource "azurerm_network_watcher" "this" {
  count = local.flow_logs_enabled && var.flow_logs.network_watcher.create ? 1 : 0

  name                = local.network_watcher_name
  location            = var.location
  resource_group_name = local.monitoring_resource_group_name
  tags                = var.tags
}

resource "azurerm_network_watcher_flow_log" "this" {
  #checkov:skip=CKV_AZURE_12:Retention is var.flow_logs.retention_days (default 365, validated 0-365, 0 keeps logs forever)
  for_each = local.flow_log_vnets

  name                 = "fl-${each.key}-${local.monitoring_resource_suffix}"
  network_watcher_name = var.flow_logs.network_watcher.create ? azurerm_network_watcher.this[0].name : local.network_watcher_name
  resource_group_name  = local.network_watcher_resource_group
  location             = var.location
  target_resource_id   = each.value
  storage_account_id   = local.flow_log_storage_account_id
  enabled              = true
  version              = 2

  retention_policy {
    enabled = var.flow_logs.retention_days > 0
    days    = var.flow_logs.retention_days
  }

  dynamic "traffic_analytics" {
    for_each = local.traffic_analytics_enabled ? [1] : []
    content {
      enabled               = true
      workspace_id          = local.log_analytics_workspace.workspace_id
      workspace_region      = local.log_analytics_workspace.location
      workspace_resource_id = local.log_analytics_workspace_id
      interval_in_minutes   = 10
    }
  }

  tags = var.tags

  # Azure creates the default Network Watcher shortly after the first VNet in a region.
  depends_on = [module.hub, module.spoke_network]
}

# ---------------
# Alerts
# ---------------
resource "azurerm_monitor_action_group" "security" {
  count = local.alerts_enabled ? 1 : 0

  name                = "ag-security-${local.monitoring_resource_suffix}"
  resource_group_name = local.monitoring_resource_group_name
  location            = "global"
  short_name          = "sra-security"

  dynamic "email_receiver" {
    for_each = var.alert_email_addresses
    content {
      name                    = "email-${email_receiver.key}"
      email_address           = email_receiver.value
      use_common_alert_schema = true
    }
  }

  tags = var.tags
}

# The workspace has local (shared key) authentication disabled, so each alert rule queries it with its own managed
# identity, which is given read access to the workspace.
resource "azurerm_monitor_scheduled_query_rules_alert_v2" "security" {
  for_each = local.log_alerts

  name                  = "alert-${each.key}-${local.monitoring_resource_suffix}"
  resource_group_name   = local.monitoring_resource_group_name
  location              = var.location
  description           = each.value.description
  severity              = each.value.severity
  scopes                = [local.log_analytics_workspace_id]
  evaluation_frequency  = "PT5M"
  window_duration       = "PT5M"
  skip_query_validation = true

  criteria {
    query                   = each.value.query
    time_aggregation_method = "Count"
    operator                = "GreaterThan"
    threshold               = 0
  }

  action {
    action_groups = [azurerm_monitor_action_group.security[0].id]
  }

  identity {
    type = "SystemAssigned"
  }

  tags = var.tags
}

resource "azurerm_role_assignment" "log_alert_reader" {
  for_each = local.log_alerts

  scope                = local.log_analytics_workspace_id
  role_definition_name = "Log Analytics Reader"
  principal_id         = azurerm_monitor_scheduled_query_rules_alert_v2.security[each.key].identity[0].principal_id
  principal_type       = "ServicePrincipal"
}

resource "azurerm_monitor_activity_log_alert" "security" {
  for_each = local.activity_alerts

  name                = "alert-${each.key}-${local.monitoring_resource_suffix}"
  resource_group_name = local.monitoring_resource_group_name
  location            = "global"
  scopes              = local.activity_alert_scopes
  description         = "Security-relevant change in the Databricks SRA resource groups: ${each.value}"

  criteria {
    category       = "Administrative"
    operation_name = each.value
    status         = "Succeeded"
  }

  action {
    action_group_id = azurerm_monitor_action_group.security[0].id
  }

  tags = var.tags

  # The SRA resource groups must exist before they can be alert scopes.
  depends_on = [azurerm_resource_group.spoke]
}

# The log search alerts skip query validation, and Azure Monitor disables a rule whose query fails for a week. Their
# tables only appear after the first record, so a rule could be disabled before it ever fires. Resource Health reports a
# failing rule as Degraded and a disabled one as Unavailable (for rules evaluated every 15 minutes or more often), so
# alert on that: https://learn.microsoft.com/azure/azure-monitor/alerts/log-alert-rule-health
resource "azurerm_monitor_activity_log_alert" "log_alert_health" {
  count = length(local.log_alerts) > 0 ? 1 : 0

  name                = "alert-log-alert-health-${local.monitoring_resource_suffix}"
  resource_group_name = local.monitoring_resource_group_name
  location            = "global"
  scopes              = [for rule in azurerm_monitor_scheduled_query_rules_alert_v2.security : rule.id]
  description         = "A security log search alert rule is failing or was disabled, so it can no longer fire."

  criteria {
    category = "ResourceHealth"

    resource_health {
      current = ["Degraded", "Unavailable"]
    }
  }

  action {
    action_group_id = azurerm_monitor_action_group.security[0].id
  }

  tags = var.tags
}

# ---------------
# Resource locks
# ---------------
# Terraform removes these locks before destroying the locked resources, so `terraform destroy` still works. They block
# deletion from the portal, CLI or other tooling, and a Terraform change that would replace a locked resource fails
# rather than deleting it. A lock also blocks deleting the resource's child and extension resources (diagnostic
# settings, role assignments, private endpoint connections), so each lock is created after, and removed before, them.
resource "azurerm_management_lock" "this" {
  for_each = local.lock_targets

  name       = "sra-cannot-delete"
  scope      = each.value
  lock_level = "CanNotDelete"
  notes      = "Databricks SRA security resource. Remove resource_locks_enabled or this lock before deleting outside Terraform."

  depends_on = [
    module.hub,
    module.hub_catalog,
    module.spoke_catalog,
    module.spoke_workspace,
    module.serverless_workspace,
    module.diagnostics,
    azurerm_network_watcher_flow_log.this,
    azurerm_role_assignment.log_alert_reader,
  ]
}

# ---------------
# Subscription baseline (optional)
# ---------------
resource "azurerm_monitor_diagnostic_setting" "activity_log" {
  count = var.subscription_baseline.enabled && local.diagnostics_enabled ? 1 : 0

  name                       = "sra-activity-log"
  target_resource_id         = local.subscription_resource_id
  log_analytics_workspace_id = local.log_analytics_workspace_id

  dynamic "enabled_log" {
    for_each = ["Administrative", "Security", "ServiceHealth", "Alert", "Recommendation", "Policy", "Autoscale", "ResourceHealth"]
    content {
      category = enabled_log.value
    }
  }
}

# Turning a plan off (destroy) returns it to the Free tier.
resource "azurerm_security_center_subscription_pricing" "this" {
  for_each = var.subscription_baseline.enabled ? toset(var.subscription_baseline.defender_plans) : toset([])

  resource_type = each.key
  tier          = "Standard"
  subplan       = each.key == "StorageAccounts" ? "DefenderForStorageV2" : null
}

data "azurerm_policy_set_definition" "nist_800_53_r5" {
  count = var.subscription_baseline.enabled && var.subscription_baseline.nist_policy ? 1 : 0

  display_name = "NIST SP 800-53 Rev. 5"
}

# Audit only: compliance appears in Azure Policy and Defender for Cloud regulatory compliance; nothing is denied or
# remediated.
resource "azurerm_subscription_policy_assignment" "nist_800_53_r5" {
  count = var.subscription_baseline.enabled && var.subscription_baseline.nist_policy ? 1 : 0

  name                 = "sra-nist-sp-800-53-r5"
  display_name         = "NIST SP 800-53 Rev. 5 (Databricks SRA, audit only)"
  subscription_id      = local.subscription_resource_id
  policy_definition_id = data.azurerm_policy_set_definition.nist_800_53_r5[0].id
  enforce              = false
}
