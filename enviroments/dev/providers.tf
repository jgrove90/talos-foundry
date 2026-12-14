# Provider requirements and configuration for this root module.
# Terraform only loads .tf files from the directory it runs in, so this must
# live in each environment. Keep dev and prod identical.
terraform {
  required_version = ">= 1.11" # use_lockfile in the S3 backend

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }

    # Pre-1.0 providers: pin exactly, bump deliberately.
    talos = {
      source  = "siderolabs/talos"
      version = "0.12.0"
    }
    tailscale = {
      source  = "tailscale/tailscale"
      version = "0.30.0"
    }

    helm = {
      source  = "hashicorp/helm"
      version = "~> 3.3"
    }
    local = {
      source  = "hashicorp/local"
      version = "~> 2.5"
    }
  }
}

# An explicit profile takes precedence over AWS_ACCESS_KEY_ID in the
# environment, which holds the state backend's (RustFS) keys. Without it,
# Terraform would call AWS with the NAS credentials.
provider "aws" {
  region  = "us-west-2"
  profile = var.aws_profile

  # kubernetes.io/cluster/<name>: how the AWS CCM recognises the cluster's
  # instances, subnets and security groups (ADR 011).
  default_tags {
    tags = merge(var.tags, {
      Project                                     = "talos-foundry"
      Cluster                                     = var.cluster_name
      ManagedBy                                   = "terraform"
      "kubernetes.io/cluster/${var.cluster_name}" = "owned"
    })
  }
}

# Auth from TAILSCALE_OAUTH_CLIENT_ID / TAILSCALE_OAUTH_CLIENT_SECRET (env.sh).
provider "tailscale" {}

# Only renders charts locally (helm_template); never connects to a cluster.
provider "helm" {}
