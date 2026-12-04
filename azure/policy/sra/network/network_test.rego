package sra.network_test

import data.sra.fixtures as f
import data.sra.network

nsg_rule(overrides) := f.change("azurerm_network_security_rule.r", "azurerm_network_security_rule", object.union(
	{
		"name": "r",
		"direction": "Inbound",
		"access": "Allow",
		"source_address_prefix": "VirtualNetwork",
		"source_address_prefixes": null,
	},
	overrides,
))

test_net001_inbound_from_internet if {
	f.has(network.deny, "SRA-NET-001") with input as f.plan([nsg_rule({"source_address_prefix": "Internet"})])
}

test_net001_inbound_from_any_in_list if {
	rule := nsg_rule({"source_address_prefix": null, "source_address_prefixes": ["10.0.0.0/8", "0.0.0.0/0"]})
	f.has(network.deny, "SRA-NET-001") with input as f.plan([rule])
}

test_net001_inbound_from_vnet_passes if not f.has(network.deny, "SRA-NET-001") with input as f.plan([nsg_rule({})])

test_net001_outbound_to_internet_passes if {
	rule := nsg_rule({"direction": "Outbound", "source_address_prefix": "*"})
	not f.has(network.deny, "SRA-NET-001") with input as f.plan([rule])
}

route(hop) := f.change("azurerm_route.r", "azurerm_route", {"address_prefix": "0.0.0.0/0", "next_hop_type": hop})

test_net002_default_route_to_internet if f.has(network.deny, "SRA-NET-002") with input as f.plan([route("Internet")])

test_net002_default_route_to_firewall_passes if {
	not f.has(network.deny, "SRA-NET-002") with input as f.plan([route("VirtualAppliance")])
}

subnet(key) := f.change_in(
	"module.spoke", $"module.spoke.azurerm_subnet.s[\"{key}\"]", "azurerm_subnet",
	f.delegated_subnet, {},
)

assoc(type, key) := f.change_in("module.spoke", $"module.spoke.{type}.s[\"{key}\"]", type, {}, {})

rt := "azurerm_subnet_route_table_association"

nsg := "azurerm_subnet_network_security_group_association"

test_net003_associated_subnets_pass if {
	changes := [
		subnet("host"), subnet("container"),
		assoc(rt, "host"), assoc(rt, "container"),
		assoc(nsg, "host"), assoc(nsg, "container"),
	]
	not f.has(network.deny, "SRA-NET-003") with input as f.plan(changes)
}

test_net003_missing_route_table if {
	changes := [subnet("host"), subnet("container"), assoc(rt, "host"), assoc(nsg, "host"), assoc(nsg, "container")]
	f.has(network.deny, "SRA-NET-003") with input as f.plan(changes)
}

test_net003_counts_per_module if {
	# Associations in another module do not count.
	other := f.change_in("module.other", "module.other.azurerm_subnet_route_table_association.x", rt, {}, {})
	f.has(network.deny, "SRA-NET-003") with input as f.plan([subnet("host"), assoc(nsg, "host"), other])
}

test_net004_threat_intel_alert if {
	policy := f.change("azurerm_firewall_policy.p", "azurerm_firewall_policy", {"threat_intelligence_mode": "Alert"})
	f.has(network.deny, "SRA-NET-004") with input as f.plan([policy])
}

test_net005_basic_firewall if {
	firewall := f.change("azurerm_firewall.f", "azurerm_firewall", {"sku_tier": "Basic"})
	f.has(network.deny, "SRA-NET-005") with input as f.plan([firewall])
}

test_net006_default_outbound if {
	s := f.change("azurerm_subnet.s", "azurerm_subnet", object.union(
		f.delegated_subnet,
		{"default_outbound_access_enabled": true},
	))
	f.has(network.warn, "SRA-NET-006") with input as f.plan([s])
}

test_net006_firewall_subnet_exempt if {
	s := f.change("azurerm_subnet.fw", "azurerm_subnet", {
		"name": "AzureFirewallSubnet",
		"default_outbound_access_enabled": true,
		"delegation": [],
	})
	not f.has(network.warn, "SRA-NET-006") with input as f.plan([s])
}

rule_group(kind, rule) := f.change(
	"azurerm_firewall_policy_rule_collection_group.g",
	"azurerm_firewall_policy_rule_collection_group",
	{$"{kind}_rule_collection": [{"name": "c", "action": "Allow", "rule": [rule]}]},
)

net_rule(destinations) := {
	"name": "r",
	"protocols": ["TCP"],
	"destination_addresses": destinations,
	"destination_ports": ["443"],
}

test_net007_network_rule_to_any if {
	f.has(network.deny, "SRA-NET-007") with input as f.plan([rule_group("network", net_rule(["*"]))])
}

test_net007_application_rule_to_any_fqdn if {
	rule := {"name": "r", "destination_fqdns": ["*"], "destination_addresses": null}
	f.has(network.deny, "SRA-NET-007") with input as f.plan([rule_group("application", rule)])
}

test_net007_specific_destination_passes if {
	not f.has(network.deny, "SRA-NET-007") with input as f.plan([rule_group("network", net_rule(["10.1.2.3"]))])
}

test_net007_deny_collection_ignored if {
	group := f.change(
		"azurerm_firewall_policy_rule_collection_group.g",
		"azurerm_firewall_policy_rule_collection_group",
		{"network_rule_collection": [{"name": "c", "action": "Deny", "rule": [net_rule(["*"])]}]},
	)
	not f.has(network.deny, "SRA-NET-007") with input as f.plan([group])
}

test_net008_whole_region_storage_tag if {
	f.has(network.deny, "SRA-NET-008") with input as f.plan([rule_group("network", net_rule(["Storage.WestUS2"]))])
}

test_net008_other_tag_passes if {
	rule := net_rule(["AzureActiveDirectory"])
	not f.has(network.deny, "SRA-NET-008") with input as f.plan([rule_group("network", rule)])
}

test_net008_excepted_rule_group_passes if {
	group := rule_group("network", net_rule(["Storage.WestUS2"]))
	exceptions := {"SRA-NET-008": [{"address": "azurerm_firewall_policy_rule_collection_group.g", "reason": "test"}]}
	not f.has(network.deny, "SRA-NET-008") with input as f.plan([group]) with data.sra.exceptions.by_rule as exceptions
}
