# METADATA
# title: Exceptions to the upstream Azure Verified Modules security rules (avmsec)
# description: >-
#   Conftest exceptions skip a rule for the whole plan, not one resource. Only add a rule here when an SRA rule
#   enforces the same control per resource, so nothing else loses coverage.
package avmsec

# AVM_SEC_2_1 (storage CMK) fails only for the flow log account, which uses Microsoft-managed keys on purpose (see
# tf/modules/hub/flow_log_storage.tf). SRA-ST-006 still requires a CMK on every other storage account.
exception contains ["AVM_SEC_2_1"]
