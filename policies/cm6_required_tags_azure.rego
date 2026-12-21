# METADATA
# title: CM-6 - Configuration Settings (Azure required tags)
# description: "Azure resource groups and storage accounts must each carry the required compliance tags."
# custom:
#   control_id: CM-6
#   framework: nist-800-53
#   severity: medium
package compliance.cm6_azure

import data.compliance.azure_plan
import rego.v1

required := {"Project", "Environment", "ManagedBy", "ComplianceScope"}

taggable_types := {"azurerm_resource_group", "azurerm_storage_account"}

deny contains msg if {
	some resource in azure_plan.resources
	resource.type in taggable_types
	provided := {key | some key, _ in resource.values.tags}
	missing := required - provided
	count(missing) > 0
	msg := sprintf(
		"[CM-6] %s: missing required tags %v. Remediation: add the missing tags to this resource.",
		[resource.address, sort(missing)],
	)
}
