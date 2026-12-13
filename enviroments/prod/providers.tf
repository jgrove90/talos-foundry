# Provider requirements and configuration for this root module.
# Terraform only loads .tf files from the directory it runs in, so this must
# live in each environment (a repo-root providers.tf is never read).
terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }

    # Pre-1.0 provider: pin exactly so rendered machine config does not change
    # underneath us between runs. Bump deliberately.
    talos = {
      source  = "siderolabs/talos"
      version = "0.12.0"
    }

    local = {
      source  = "hashicorp/local"
      version = "~> 2.5"
    }
  }
}

provider "aws" {
  region = "us-west-2"
}
