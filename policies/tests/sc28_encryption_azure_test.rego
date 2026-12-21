package compliance.sc28_azure_test

import data.compliance.sc28_azure
import rego.v1

plan(values) := {"planned_values": {"root_module": {"resources": [{
	"address": "azurerm_storage_account.primary",
	"type": "azurerm_storage_account",
	"values": values,
}]}}}

test_compliant_storage_account_passes if {
	denials := sc28_azure.deny with input as plan({
		"infrastructure_encryption_enabled": true,
		"min_tls_version": "TLS1_2",
	})
	count(denials) == 0
}

test_disabled_infrastructure_encryption_fails if {
	denials := sc28_azure.deny with input as plan({
		"infrastructure_encryption_enabled": false,
		"min_tls_version": "TLS1_2",
	})
	count(denials) == 1
	some msg in denials
	contains(msg, "[SC-28] azurerm_storage_account.primary:")
	contains(msg, "set infrastructure_encryption_enabled = true")
}

test_older_tls_fails if {
	denials := sc28_azure.deny with input as plan({
		"infrastructure_encryption_enabled": true,
		"min_tls_version": "TLS1_1",
	})
	count(denials) == 1
	some msg in denials
	contains(msg, "[SC-28] azurerm_storage_account.primary:")
	contains(msg, `set min_tls_version = "TLS1_2"`)
}

test_missing_values_fail if {
	denials := sc28_azure.deny with input as plan({})
	count(denials) == 2
}
