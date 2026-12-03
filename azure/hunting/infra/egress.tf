# Per-tenant egress. The ingestion pipeline runs on classic compute in the spoke VNet, so its traffic leaves through the
# SRA firewall. Only the event hub namespaces of enabled tenants, and the Entra token endpoint, are allowed.
#
# Event Hubs speaks Kafka over TLS on 9093. Application rules match the TLS SNI, so the namespace host is allowed
# without enabling the firewall's DNS proxy. Verify this on the first tenant; if the firewall rejects it, use a network
# rule with destination_fqdns and enable DNS proxy on the firewall policy instead.
#
# No rule collection group is created unless the SRA provides both the firewall policy and the IP group of the
# workspace subnets; otherwise allow the same destinations on your own egress control.

resource "azurerm_firewall_policy_rule_collection_group" "tenant_egress" {
  count = local.platform.firewall_policy_id != null && local.platform.egress_ip_group_id != null ? 1 : 0

  name               = "managed-hunting-tenant-egress"
  firewall_policy_id = local.platform.firewall_policy_id
  priority           = var.egress_rule_collection_priority

  application_rule_collection {
    name     = "managed-hunting-ingest"
    priority = 100
    action   = "Allow"

    rule {
      name              = "entra-token-endpoint"
      source_ip_groups  = [local.platform.egress_ip_group_id]
      destination_fqdns = [local.login_host]
      protocols {
        type = "Https"
        port = 443
      }
    }

    dynamic "rule" {
      for_each = local.enabled_tenants
      content {
        name              = "eventhub-${rule.key}"
        source_ip_groups  = [local.platform.egress_ip_group_id]
        destination_fqdns = [rule.value.eventhub_fqdn]
        protocols {
          type = "Https"
          port = 9093
        }
      }
    }
  }
}
