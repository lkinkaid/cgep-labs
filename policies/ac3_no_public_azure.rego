# METADATA
# title: AC-3 - Access Enforcement (Azure Storage public access)
# description: "Azure storage accounts must disallow anonymous public access to blobs and containers."
# custom:
#   control_id: AC-3
#   framework: nist-800-53
#   severity: critical
package compliance.ac3_azure

import data.compliance.azure_plan
import rego.v1

deny contains msg if {
	some resource in azure_plan.resources
	resource.type == "azurerm_storage_account"
	not resource.values.allow_nested_items_to_be_public == false
	msg := sprintf(
		"[AC-3] %s: public access is not blocked. Remediation: set allow_nested_items_to_be_public = false.",
		[resource.address],
	)
}
