# Per-tenant egress. Everything in this stack runs on serverless compute, so egress is controlled by the spoke
# workspace's serverless network policy, not the SRA firewall. This stack owns that policy: it copies SRA's spoke
# allowlist and ingress rules (spoke_platform.serverless_egress) and adds the Entra token endpoint and the Event Hubs
# namespaces of enabled tenants. Onboarding or offboarding a tenant changes this policy and nothing in azure/tf.
#
# SRA keeps owning the workspace binding. After the first apply here, set spoke_network_policy_override to
# network_policy_id (an output of this stack) in the SRA tfvars and apply azure/tf. Until then the spoke stays on SRA's
# policy and ingestion cannot reach customer event hubs; the check below warns on every plan.
#
# The policy is workspace-wide: every serverless workload in the spoke, not only the pipeline, can reach enabled
# tenants' Event Hubs namespaces. Only hunt-platform can read the ingest app's secret, which is what reading a hub
# requires.

locals {
  egress = local.platform.serverless_egress

  hunt_allowed_domains = distinct(concat(
    local.egress.allowed_domains,
    [local.login_host],
    [for t in values(local.enabled_tenants) : t.eventhub_fqdn],
  ))
}

resource "databricks_account_network_policy" "hunt" {
  provider = databricks.account

  network_policy_id = "np-${local.platform.resource_suffix}-hunt"
  account_id        = local.platform.databricks_account_id
  egress = {
    network_access = {
      restriction_mode = "RESTRICTED_ACCESS"
      allowed_internet_destinations = [for d in local.hunt_allowed_domains : {
        destination               = d
        internet_destination_type = "DNS_NAME"
      }]
      policy_enforcement = {
        enforcement_mode = "ENFORCED"
      }
    }
  }
  ingress         = local.egress.ingress
  ingress_dry_run = local.egress.ingress_dry_run

  lifecycle {
    precondition {
      condition     = local.egress.sra_managed
      error_message = "The spoke uses existing_network_policy_id, whose allowlist SRA does not know, so this stack cannot copy it. Add the login host and tenants' Event Hubs namespaces to that policy yourself, or let SRA manage the spoke policy."
    }
  }
}

check "spoke_bound_to_hunt_policy" {
  assert {
    condition     = local.egress.bound_policy_id == databricks_account_network_policy.hunt.network_policy_id
    error_message = "The spoke workspace is bound to ${coalesce(local.egress.bound_policy_id, "the account default policy")}, not ${databricks_account_network_policy.hunt.network_policy_id}. Set spoke_network_policy_override = \"${databricks_account_network_policy.hunt.network_policy_id}\" in the SRA tfvars and apply azure/tf, or ingestion cannot reach customer event hubs."
  }
}
