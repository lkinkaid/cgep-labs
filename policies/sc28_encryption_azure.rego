# METADATA
# title: SC-28 - Encryption at Rest (Azure Storage)
# description: "Azure storage accounts must have infrastructure encryption enabled and a minimum TLS version of TLS1_2."
# custom:
#   control_id: SC-28
#   framework: nist-800-53
#   severity: high
package compliance.sc28_azure

import data.compliance.azure_plan
import rego.v1

deny contains msg if {
	some resource in storage_accounts
	not resource.values.infrastructure_encryption_enabled == true
	msg := sprintf(
		"[SC-28] %s: infrastructure encryption is not enabled. Remediation: set infrastructure_encryption_enabled = true.",
		[resource.address],
	)
}

deny contains msg if {
	some resource in storage_accounts
	not resource.values.min_tls_version == "TLS1_2"
	msg := sprintf(
		`[SC-28] %s: minimum TLS version is not TLS1_2. Remediation: set min_tls_version = "TLS1_2".`,
		[resource.address],
	)
}

storage_accounts contains resource if {
	some resource in azure_plan.resources
	resource.type == "azurerm_storage_account"
}
