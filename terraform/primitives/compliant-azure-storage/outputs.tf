output "resource_group_name" {
  value       = azurerm_resource_group.lab.name
  description = "Resource group containing the lab storage account."
}

output "storage_account_name" {
  value       = azurerm_storage_account.primary.name
  description = "Globally unique name of the lab storage account."
}

output "storage_account_id" {
  value       = azurerm_storage_account.primary.id
  description = "Azure resource ID of the lab storage account."
}

output "infrastructure_encryption_enabled" {
  value       = azurerm_storage_account.primary.infrastructure_encryption_enabled
  description = "Whether Azure Storage infrastructure encryption is enabled."
}

output "min_tls_version" {
  value       = azurerm_storage_account.primary.min_tls_version
  description = "Minimum TLS version of the storage account endpoint."
}

output "versioning_enabled" {
  value       = one(azurerm_storage_account.primary.blob_properties).versioning_enabled
  description = "Whether blob versioning is enabled."
}
