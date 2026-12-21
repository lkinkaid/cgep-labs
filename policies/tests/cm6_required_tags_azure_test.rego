package compliance.cm6_azure_test

import data.compliance.cm6_azure
import rego.v1

required_tags := {
	"Project": "cgep-lab",
	"Environment": "dev",
	"ManagedBy": "terraform",
	"ComplianceScope": "cge-followup-lab",
}

plan(group_values, account_values) := {"planned_values": {"root_module": {"resources": [
	{
		"address": "azurerm_resource_group.lab",
		"type": "azurerm_resource_group",
		"values": group_values,
	},
	{
		"address": "azurerm_storage_account.primary",
		"type": "azurerm_storage_account",
		"values": account_values,
	},
]}}}

test_tags_on_both_resources_pass if {
	denials := cm6_azure.deny with input as plan({"tags": required_tags}, {"tags": required_tags})
	count(denials) == 0
}

test_resource_group_tags_do_not_cover_storage_account if {
	denials := cm6_azure.deny with input as plan({"tags": required_tags}, {})
	count(denials) == 1
	some msg in denials
	contains(msg, "[CM-6] azurerm_storage_account.primary:")
	contains(msg, `["ComplianceScope", "Environment", "ManagedBy", "Project"]`)
}

test_missing_resource_group_tag_fails if {
	group_tags := object.remove(required_tags, {"ComplianceScope"})
	denials := cm6_azure.deny with input as plan({"tags": group_tags}, {"tags": required_tags})
	count(denials) == 1
	some msg in denials
	contains(msg, "[CM-6] azurerm_resource_group.lab:")
	contains(msg, `["ComplianceScope"]`)
}
