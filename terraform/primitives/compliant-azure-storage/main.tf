terraform {
  required_version = ">= 1.6"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }
}

# AzureRM 4.x needs an explicit subscription for live plans. Set
# ARM_SUBSCRIPTION_ID in the shell rather than storing it in Terraform.
provider "azurerm" {
  features {}
}

resource "random_id" "storage_suffix" {
  byte_length = 4
}

locals {
  tags = {
    Project         = var.project_name
    Environment     = var.environment
    ManagedBy       = "terraform"
    ComplianceScope = "cge-followup-lab"
  }

  # Reserve eight of Azure's 24 characters for the random hex suffix.
  storage_prefix = substr("${replace(var.project_name, "-", "")}${var.environment}", 0, 16)
}

resource "azurerm_resource_group" "lab" {
  name     = "${var.project_name}-${var.environment}-rg"
  location = var.location
  tags     = local.tags
}

resource "azurerm_storage_account" "primary" {
  name                     = "${local.storage_prefix}${random_id.storage_suffix.hex}"
  resource_group_name      = azurerm_resource_group.lab.name
  location                 = azurerm_resource_group.lab.location
  account_tier             = "Standard"
  account_replication_type = "LRS"

  infrastructure_encryption_enabled = true
  min_tls_version                   = "TLS1_2"
  allow_nested_items_to_be_public   = false

  # Sandbox only: the lab accesses the endpoint from a laptop, and AzureRM
  # uses shared-key authorization for its storage data-plane calls by default.
  public_network_access_enabled = true
  shared_access_key_enabled     = true

  blob_properties {
    versioning_enabled = true

    delete_retention_policy {
      days = 7
    }

    container_delete_retention_policy {
      days = 7
    }
  }

  # Azure resource group tags aren't inherited.
  tags = local.tags
}
