# Lab F4: First compliant resource on Azure

Adapted from the [community F4 guide](https://github.com/GRCEngClub/cgep-community-labs/blob/main/guides/f4_first_compliant_resource_azure.md). This sandbox workspace creates a resource group and a Standard LRS storage account. Defaults are `cgep-lab`, `dev`, and `eastus`.

| Control | Terraform configuration |
| --- | --- |
| SC-28 | Enable infrastructure encryption and set the minimum TLS version to `TLS1_2`. |
| AC-3 | Block anonymous public access to blobs and containers. |
| CM-6 | Tag each resource with `Project`, `Environment`, `ManagedBy`, and `ComplianceScope`. |
| AU-3 / AU-6 | Enable blob versioning and seven-day soft delete for blobs and containers. This preserves prior object states; it does not configure diagnostic access logging or review. |

The sandbox endpoint remains reachable over the public network and permits shared-key authorization for the provider's data-plane operations. Blocking anonymous blob access does not make the endpoint private. Do not use the lab as a production storage baseline.

## Validate offline

From the repository root:

```bash
LAB=terraform/primitives/compliant-azure-storage
terraform -chdir="$LAB" fmt -check -recursive
terraform -chdir="$LAB" init -backend=false -input=false
terraform -chdir="$LAB" validate
terraform -chdir="$LAB" test -test-directory=offline-tests -no-color
opa test -v policies/
```

The mocked Terraform tests require Terraform 1.7+; the workspace itself supports 1.6+. The tests use the real provider schemas and plan only. Provider installation may need registry access, but these commands don't need Azure credentials or create Azure resources.

## Plan and gate in an Azure sandbox

Sign in and select a sandbox subscription where you can create and delete resource groups and storage accounts. Check the selected subscription before continuing.

```bash
az login
az account set --subscription "<sandbox-subscription-name-or-id>"
az account show --output table
```

From the repository root, copy the configuration into a private run directory so binary plans, raw plan JSON, and eventual state stay out of the checkout. Keep that directory for the rest of the lab.

```bash
export ARM_SUBSCRIPTION_ID="$(az account show --query id -o tsv)"
export ARM_RESOURCE_PROVIDER_REGISTRATIONS=none
LAB=terraform/primitives/compliant-azure-storage
RUN_DIR="$(mktemp -d "$HOME/cgep-f4.XXXXXX")"
printf 'Keep this directory until cleanup: %s\n' "$RUN_DIR"
cp "$LAB/"*.tf "$RUN_DIR/"
if [ -f "$LAB/.terraform.lock.hcl" ]; then cp "$LAB/.terraform.lock.hcl" "$RUN_DIR/"; fi

terraform -chdir="$RUN_DIR" init -input=false
terraform -chdir="$RUN_DIR" plan -input=false -out=tfplan
./scripts/policy-gate.sh --cloud azure --workspace "$RUN_DIR" \
  --evidence-dir "$RUN_DIR/gate-pass"
```

Use `--cloud azure` to select the Azure namespaces; the shared gate defaults to AWS for earlier labs. In Azure mode it uses `jq` to require the F4 resource group and storage account in the plan rather than passing a plan the policies wouldn't inspect. The gate checks SC-28, AC-3, and CM-6, not the live account or the retention settings.

Before deploying, test the failure path in the private copy: change `infrastructure_encryption_enabled` to `false`, regenerate `tfplan`, and rerun the gate with `--evidence-dir "$RUN_DIR/gate-fail"`. Expect exit `1` and an SC-28 finding. Don't apply that plan. Restore `true`, regenerate the plan, and review and gate the restored plan before applying it. Keep raw plans and state private; only share sanitized results.

## Deploy, verify, and tear down

Provider auto-registration is disabled above so planning doesn't register providers in the subscription. Before applying, check `az provider show --namespace Microsoft.Storage --query registrationState -o tsv`. If it's not registered, register only `Microsoft.Storage` with `az provider register --namespace Microsoft.Storage --wait`. This is a subscription-level change, not a Terraform lab resource.

Apply only the reviewed passing `tfplan`. Use `az storage account show` to verify the TLS floor, infrastructure encryption, and anonymous access settings; compare the account and resource group tags with `az group show`. Use `az storage account blob-service-properties show` to verify versioning and both soft-delete policies.

When finished, preview a destroy plan and make sure it targets only the lab resource group, storage account, and random name suffix. Apply that saved destroy plan, confirm `terraform state list` is empty, and check that `az group exists` returns `false` for the lab group. Leave the subscription's provider registration in place.

See the [completed run and sanitized evidence](../../../evidence/lab-f4/summary.md) for the observed results.
