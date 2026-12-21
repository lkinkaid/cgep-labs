package compliance.azure_plan

import rego.v1

# Only the root module and modules under child_modules own planned resources.
resources contains resource if {
	walk(input.planned_values.root_module, [path, planned_module])
	every segment in path {
		module_path_segment(segment)
	}
	some resource in planned_module.resources
}

module_path_segment(segment) if segment == "child_modules"

module_path_segment(segment) if is_number(segment)
