package compliance.ac3_azure_test

import data.compliance.ac3_azure
import rego.v1

storage_account(address, values) := {
	"address": address,
	"type": "azurerm_storage_account",
	"values": values,
}

plan(values) := {"planned_values": {"root_module": {"resources": [
	storage_account("azurerm_storage_account.primary", values),
]}}}

test_public_access_blocked_passes if {
	denials := ac3_azure.deny with input as plan({"allow_nested_items_to_be_public": false})
	count(denials) == 0
}

test_public_access_allowed_fails if {
	denials := ac3_azure.deny with input as plan({"allow_nested_items_to_be_public": true})
	count(denials) == 1
	some msg in denials
	contains(msg, "[AC-3] azurerm_storage_account.primary:")
	contains(msg, "set allow_nested_items_to_be_public = false")
}

test_missing_public_access_setting_fails if {
	denials := ac3_azure.deny with input as plan({})
	count(denials) == 1
}

test_nested_storage_account_is_checked if {
	address := "module.outer.module.inner.azurerm_storage_account.primary"
	nested_plan := {"planned_values": {"root_module": {"child_modules": [{
		"address": "module.outer",
		"child_modules": [{
			"address": "module.outer.module.inner",
			"resources": [storage_account(address, {"allow_nested_items_to_be_public": true})],
		}],
	}]}}}
	denials := ac3_azure.deny with input as nested_plan
	count(denials) == 1
	some msg in denials
	contains(msg, sprintf("[AC-3] %s:", [address]))
}
