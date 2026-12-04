# Helpers shared by the SRA plan policies. Input is `terraform show -json <plan>`.
#
# Rules read resource_changes[].change.after (the planned attributes) rather than planned_values, because only
# resource_changes says which attributes are unknown until apply (change.after_unknown). Rules must not fail a
# resource just because a value is computed at apply time.
package sra.lib

# Managed resources of a type that will exist after apply (created, updated, replaced or unchanged).
resources(type) := [r |
	some r in input.resource_changes
	r.mode == "managed"
	r.type == type
	r.change.actions != ["delete"]
]

# The module a resource is in ("" for the root module).
module_of(r) := object.get(r, "module_address", "")

# Resources of a type in a given module.
resources_in(type, module) := [r |
	some r in resources(type)
	module_of(r) == module
]

# True when an attribute is only known at apply time.
unknown(r, attr) if r.change.after_unknown[attr] == true

# Address with count/for_each indexes removed, e.g. module.hub[0].azurerm_x.y[0] -> module.hub.azurerm_x.y.
# Exceptions are written against this form so they cover every instance.
base_address(address) := regex.replace(address, `\[[^\]]*\]`, "")

# True when a rule has a recorded exception for this resource (see sra/exceptions).
excepted(id, r) if {
	some e in data.sra.exceptions.by_rule[id]
	e.address == base_address(r.address)
}

msg(id, control, r, text) := $"{id} [NIST 800-53 {control}] {r.address}: {text}"
