# METADATA
# title: Hub-and-spoke network controls (NSGs, routing to the firewall, the firewall itself)
package sra.network

import data.sra.lib

internet_sources := {"*", "Internet", "0.0.0.0/0", "Any", "any"}

# SRA-NET-001: nothing is allowed in from the internet; the workspace is reached through private link and the firewall.
# METADATA
# title: Blocking SRA network rules
# scope: document
# entrypoint: true
deny contains lib.msg(
	"SRA-NET-001", "SC-7", r,
	$"inbound Allow rule {r.change.after.name} accepts internet traffic",
) if {
	some r in lib.resources("azurerm_network_security_rule")
	r.change.after.direction == "Inbound"
	r.change.after.access == "Allow"
	some s in nsg_rule_sources(r.change.after)
	s in internet_sources
}

# SRA-NET-002: the default route must go to the firewall, never straight to the internet.
deny contains lib.msg("SRA-NET-002", "SC-7(5)", r, text) if {
	some r in lib.resources("azurerm_route")
	r.change.after.address_prefix == "0.0.0.0/0"
	r.change.after.next_hop_type != "VirtualAppliance"
	text := $"0.0.0.0/0 must route to VirtualAppliance (the firewall), got {r.change.after.next_hop_type}"
}

# SRA-NET-003: every Databricks subnet must have an NSG and a route table (forced tunnelling to the firewall).
deny contains text if {
	some m in {lib.module_of(s) | some s in lib.resources("azurerm_subnet"); databricks_delegated(s)}
	n := count([s | some s in lib.resources_in("azurerm_subnet", m); databricks_delegated(s)])
	some type in ["azurerm_subnet_route_table_association", "azurerm_subnet_network_security_group_association"]
	have := count(lib.resources_in(type, m))
	have < n
	text := $"SRA-NET-003 [NIST 800-53 SC-7] {module_label(m)} has {n} Databricks subnet(s) but only {have} {type}(s)"
}

# SRA-NET-004: the firewall must block known-malicious IPs and domains, not just alert.
deny contains lib.msg("SRA-NET-004", "SI-4", r, $"threat_intelligence_mode must be Deny, got {mode}") if {
	some r in lib.resources("azurerm_firewall_policy")
	mode := r.change.after.threat_intelligence_mode
	mode != "Deny"
}

# SRA-NET-005: Basic firewall has no threat-intelligence deny mode and limited throughput.
deny contains lib.msg("SRA-NET-005", "SC-7", r, "firewall sku_tier must be Standard or Premium") if {
	some r in lib.resources("azurerm_firewall")
	r.change.after.sku_tier == "Basic"
}

# SRA-NET-006: Azure default outbound access gives subnets an implicit internet path that bypasses the firewall.
# METADATA
# title: SRA network warnings
# scope: document
# entrypoint: true
warn contains lib.msg(
	"SRA-NET-006", "SC-7(5)", r,
	"default_outbound_access_enabled should be false; egress should only leave through the firewall",
) if {
	some r in lib.resources("azurerm_subnet")
	not r.change.after.name in platform_subnets
	r.change.after.default_outbound_access_enabled == true
}

# Azure-managed subnets that need their own internet path.
platform_subnets := {"AzureFirewallSubnet", "AzureFirewallManagementSubnet", "GatewaySubnet", "AzureBastionSubnet"}

# Union of source_address_prefix and source_address_prefixes; either may be null or absent.
nsg_rule_sources(after) := ({object.get(after, "source_address_prefix", null)} | multiple) - {null} if {
	multiple := {s | some s in after.source_address_prefixes}
}

databricks_delegated(subnet) if {
	some d in subnet.change.after.delegation
	some s in d.service_delegation
	s.name == "Microsoft.Databricks/workspaces"
}

module_label("") := "root module"

module_label(m) := m if m != ""
