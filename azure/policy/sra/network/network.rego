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

# SRA-NET-007: the firewall is the only egress control for classic compute, so no allow rule may open everything.
deny contains lib.msg("SRA-NET-007", "SC-7(5)", fr.r, $"{fr.kind} rule {fr.rule.name} allows any destination") if {
	some fr in firewall_rules
	open_destination(fr.rule)
}

# SRA-NET-008: a whole-service tag lets classic compute send data to any account in the region, including ones outside
# your organisation. SRA uses a storage service endpoint policy and Event Hubs FQDNs instead
# (var.classic_storage_access, var.legacy_hive_metastore_access); record an exception to opt back into a service tag.
deny contains lib.msg("SRA-NET-008", "AC-4", fr.r, text) if {
	some fr in firewall_rules
	fr.kind == "network"
	not lib.excepted("SRA-NET-008", fr.r)
	some d in fr.rule.destination_addresses
	split(d, ".")[0] in data_service_tags
	protocols := concat("/", fr.rule.protocols)
	text := concat(" ", [
		$"network rule {fr.rule.name} allows every {d} endpoint in the region ({protocols});",
		"data can leave to accounts outside your organisation",
	])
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

# Allow rules in firewall policy rule collection groups, one entry per rule.
firewall_rules contains {"r": r, "kind": kind, "rule": rule} if {
	some r in lib.resources("azurerm_firewall_policy_rule_collection_group")
	some kind in ["network", "application"]
	some collection in r.change.after[$"{kind}_rule_collection"]
	collection.action == "Allow"
	some rule in collection.rule
}

any_destinations := {"*", "0.0.0.0/0", "Internet", "AzureCloud"}

open_destination(rule) if {
	some d in object.get(rule, "destination_addresses", [])
	d in any_destinations
}

open_destination(rule) if "*" in object.get(rule, "destination_fqdns", [])

# Azure service tags that cover every customer's data endpoints in a region, not only your own.
data_service_tags := {"Storage", "EventHub", "Sql", "AzureCosmosDB", "ServiceBus", "AzureDataLake"}
