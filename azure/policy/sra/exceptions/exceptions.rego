# Recorded exceptions to the SRA plan policies. Every exception needs a reason a reviewer can check against the code.
# Addresses have count/for_each indexes removed (see sra.lib.base_address), so one entry covers every instance.
package sra.exceptions

flow_logs := "module.hub.azurerm_storage_account.flow_logs"

by_rule := {
	"SRA-ST-003": [{
		"address": flow_logs,
		"reason": concat(" ", [
			"Network Watcher writes flow logs with the account key; it does not support Entra ID for this.",
			"Microsoft documents that rotating the account's access keys stops flow logs",
			"(learn.microsoft.com/azure/network-watcher/nsg-flow-logs-overview, Storage account).",
			"Nothing else uses the account. See tf/modules/hub/flow_log_storage.tf.",
		]),
	}],
	"SRA-ST-004": [{
		"address": flow_logs,
		"reason": concat(" ", [
			"Network Watcher reaches the account as a trusted service through the public endpoint's firewall,",
			"which denies everything else. This is Microsoft's",
			"documented setup (learn.microsoft.com/azure/network-watcher/frequently-asked-questions, flow logs",
			"with a storage account behind a firewall). See tf/modules/hub/flow_log_storage.tf.",
		]),
	}],
	"SRA-ST-006": [{
		"address": flow_logs,
		"reason": concat(" ", [
			"Flow logs hold network metadata only; Microsoft-managed keys are accepted.",
			"See tf/modules/hub/flow_log_storage.tf.",
		]),
	}],
}
