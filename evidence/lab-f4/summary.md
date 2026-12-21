# Lab F4 — First Compliant Resource on Azure

- Run date (UTC): 2026-12-21
- Azure location: `eastus` · Terraform `1.17.3` · AzureRM `4.81.0`
- Workspace: [`terraform/primitives/compliant-azure-storage/`](../../terraform/primitives/compliant-azure-storage/README.md)
- Evidence: [sanitized results from the live run](results.json)

| Checkpoint | Observed result |
| --- | --- |
| Offline validation | Terraform initialization, formatting, and validation passed. Both mocked Terraform tests and all 19 OPA tests passed. |
| Compliant Azure plan | Planned three creates: a resource group, a storage account, and Terraform's local random name suffix. Conftest accepted the plan in all three Azure namespaces. |
| Negative Azure plan | Disabled infrastructure encryption in a separate private copy. Conftest exited `1` with only the expected SC-28 finding. This plan was never applied. |
| Deploy and verify | Registered `Microsoft.Storage` and applied only the passing plan. Azure reported TLS 1.2, infrastructure encryption enabled, anonymous blob access blocked, and all four tags on both resources. Azure also reported blob versioning and seven-day soft delete for blobs and containers. |
| Teardown | Checked that only the lab storage account was in the resource group. Applied a destroy plan containing exactly the three lab entries. Afterward Terraform listed no state addresses and Azure confirmed the resource group was gone. The subscription's provider registration was left in place. |

The gate checks planned SC-28, AC-3, and CM-6 settings. The separate Azure CLI checks verified the deployed configuration; versioning and soft delete are recovery settings, not proof of diagnostic access logging or review. Raw Terraform plans, state, account identifiers, and full command output are not included in the evidence.
