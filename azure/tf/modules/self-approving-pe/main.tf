# This module is loosely based on https://medium.com/@lbrown22_18418/auto-approving-private-endpoints-using-terraform-e79d9f61d5dd

locals {
  # Approve only the connection from this NCC rule's endpoint: match the endpoint's name exactly (the last segment of
  # its resource ID, not a suffix, which another endpoint's name could share). Approved is accepted so that later plans,
  # after this module approved it, still resolve; a Rejected or Disconnected connection is never re-approved.
  matching_connections = [
    for pe in data.azapi_resource.this.output.properties.privateEndpointConnections : pe.name
    if reverse(split("/", pe.properties.privateEndpoint.id))[0] == databricks_mws_ncc_private_endpoint_rule.this.endpoint_name
    && contains(["Pending", "Approved"], pe.properties.privateLinkServiceConnectionState.status)
  ]
  pe_name            = one(local.matching_connections)
  ncc_description_id = var.network_connectivity_config_name == "" ? "NCC ID: ${var.network_connectivity_config_id}" : "NCC Name: ${var.network_connectivity_config_name}"
  update_body = {
    properties = {
      privateLinkServiceConnectionState = {
        description = "Approved for Databricks ${local.ncc_description_id}"
        status      = "Approved"
      }
    }
  }
}

resource "databricks_mws_ncc_private_endpoint_rule" "this" {
  network_connectivity_config_id = var.network_connectivity_config_id
  resource_id                    = var.resource_id
  group_id                       = var.group_id
}

data "azapi_resource" "this" {
  type                   = var.data_api_type
  resource_id            = var.resource_id
  response_export_values = ["properties.privateEndpointConnections"]
  depends_on             = [databricks_mws_ncc_private_endpoint_rule.this]
}

resource "azapi_update_resource" "this" {
  type      = var.update_api_type
  name      = local.pe_name
  parent_id = var.resource_id
  body      = local.update_body

  lifecycle {
    precondition {
      condition     = length(local.matching_connections) == 1
      error_message = "Expected exactly one pending or approved private endpoint connection from ${databricks_mws_ncc_private_endpoint_rule.this.endpoint_name} on ${var.resource_id}, found ${length(local.matching_connections)}. Approve or reject it manually."
    }
  }
}
