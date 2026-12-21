# Use the provider schemas without contacting Azure or applying a plan.
mock_provider "azurerm" {}
mock_provider "random" {}

run "baseline" {
  command = plan

  assert {
    condition = (
      output.infrastructure_encryption_enabled &&
      output.min_tls_version == "TLS1_2" &&
      !azurerm_storage_account.primary.allow_nested_items_to_be_public
    )
    error_message = "The account must enable infrastructure encryption, require TLS 1.2, and block anonymous blob and container access."
  }

  assert {
    condition = (
      azurerm_resource_group.lab.tags == tomap({
        Project         = "cgep-lab"
        Environment     = "dev"
        ManagedBy       = "terraform"
        ComplianceScope = "cge-followup-lab"
      }) &&
      azurerm_storage_account.primary.tags == azurerm_resource_group.lab.tags
    )
    error_message = "The resource group and storage account must each carry all four compliance tags."
  }

  assert {
    condition = (
      output.versioning_enabled &&
      one(one(azurerm_storage_account.primary.blob_properties).delete_retention_policy).days == 7 &&
      one(one(azurerm_storage_account.primary.blob_properties).container_delete_retention_policy).days == 7
    )
    error_message = "Blob versioning and seven-day soft delete for blobs and containers must be configured."
  }
}

run "long_name_leaves_room_for_suffix" {
  command = plan

  variables {
    project_name = "long-project-name1234"
    environment  = "staging"
  }

  assert {
    condition = (
      can(regex("^[a-z0-9]{16}$", local.storage_prefix)) &&
      random_id.storage_suffix.byte_length == 4
    )
    error_message = "The sanitized prefix must leave eight of the 24 allowed characters for the random hex suffix."
  }
}
