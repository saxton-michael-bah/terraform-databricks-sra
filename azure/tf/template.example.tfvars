databricks_account_id = "00000000-0000-0000-0000-000000000000"
hub_resource_suffix   = "srahub"
hub_vnet_cidr         = "10.0.0.0/22"
location              = "westus2"
resource_suffix       = "spoke"
tags = {
  Owner = "john.smith@company.com"
}
workspace_vnet = {
  cidr = "10.0.4.0/22"
  # encryption_enabled = true  # Auto-enabled when workspace_security_compliance.compliance_security_profile_enabled = true
}

# Network mode: create_workspace_vnet defaults to true for SRA-managed network
# create_workspace_vnet = true

# Optional: Disable customer-managed keys if needed (defaults to enabled)
# cmk_enabled = false

# Key Vault access for the Terraform runner. The CMK key vault denies public network access by default, and Terraform
# creates keys through the vault's data plane. If Terraform runs outside the hub VNet (e.g. a laptop or hosted CI
# runner), list its public IPs for the initial deployment, then remove them once a runner inside the hub VNet exists.
# key_vault_allowed_ip_ranges = ["203.0.113.10"]

# Optional: Premium firewall adds IDPS (enabled in Deny mode) and TLS inspection
# hub_firewall_sku = "Premium"

# Optional: Diagnostic logging. SRA creates a Log Analytics workspace in the hub; set this to use an existing one.
# existing_log_analytics_workspace_id = "/subscriptions/.../resourceGroups/.../providers/Microsoft.OperationalInsights/workspaces/..."
# log_analytics_retention_days        = 365

# Optional: Security alerts (firewall threat intel/IDPS, Key Vault access denied, deletion of security resources)
# alert_email_addresses = ["security-team@example.com"]

# Optional: Resilience and protection. Defaults shown.
# hub_firewall_availability_zones = ["1", "2", "3"]  # [] in regions without availability zones
# storage_replication_type        = "GZRS"           # "GRS" in regions without availability zones
# resource_locks_enabled          = true

# Optional: VNet flow logs (on by default). Set network_watcher.create = true if Azure does not create Network Watchers
# automatically in your subscription.
# flow_logs = {
#   retention_days            = 365
#   traffic_analytics_enabled = true
# }

# Optional: Subscription-wide baseline (Activity Log export, Defender for Cloud plans, NIST SP 800-53 Rev. 5 audit policy)
# subscription_baseline = {
#   enabled = true
# }

# Optional: Enhanced security compliance. Recommended for NIST 800-53 / FedRAMP workloads: enable the compliance
# security profile with the standards that match your authorization (see the Databricks security profile docs).
# workspace_security_compliance = {
#   compliance_security_profile_enabled   = true
#   compliance_security_profile_standards = ["HIPAA"]
#   enhanced_security_monitoring_enabled  = true
#   automatic_cluster_update_enabled      = true
# }

# Optional: Context-based ingress control - restrict public workspace access to these IP ranges
# Start with dry_run = true and review system.access.inbound_network before enforcing
# workspace_ingress_control = {
#   enabled           = true
#   dry_run           = true
#   allowed_ip_ranges = ["203.0.113.0/24"]
# }

# Optional: Service Direct Private Link for performance-intensive services (Lakebase Autoscaling, Zerobus Ingest)
# Requires the "Private Connectivity for Performance-Intensive Services" account preview
# create_service_direct_private_endpoint = true

subscription_id = "ffffffff-ffff-ffff-ffff-ffffffffffff"

# Optional: Azure Government. See template_azure_gov.example.tfvars
# azure_environment = "usgovernment"
