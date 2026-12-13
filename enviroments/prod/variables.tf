# Production Environment Variables
# These override global defaults for production-specific settings

variable "cluster_name" {
  description = "Name of the Kubernetes cluster"
  type        = string
  default     = "talos-prod"
}

variable "environment" {
  description = "Deployment environment"
  type        = string
  default     = "prod"
}

variable "talos_api_allowed_cidrs" {
  description = "CIDR blocks allowed to access Talos API (restricted for prod)"
  type        = list(string)
  default     = [] # Should be set in terraform.tfvars with specific CIDRs
}

variable "enable_strict_egress" {
  description = "Whether to restrict egress traffic"
  type        = bool
  default     = true # Strict egress for prod
}

variable "compute_key_name" {
  description = "Optional EC2 key pair name attached to compute module instances."
  type        = string
  default     = ""
}

variable "control_plane_private_ips" {
  description = "Optional static private IPv4 addresses for control plane instances."
  type        = list(string)
  default     = []
}

variable "common_tags" {
  description = "Common tags applied to all resources."
  type        = map(string)
}

variable "vpc_cidr_block" {
  description = "CIDR block for the VPC."
  type        = string
}

variable "additional_iam_policies" {
  description = "Additional IAM policies to attach to EC2 role"
  type        = list(string)
  default     = []
}

variable "talos_version" {
  description = "Talos release (vX.Y.Z). Selects the control plane AMI; its vX.Y prefix is the machine config contract."
  type        = string
  default     = "v1.14.1"

  validation {
    condition     = can(regex("^v[0-9]+\\.[0-9]+\\.[0-9]+$", var.talos_version))
    error_message = "talos_version must be a full release version such as v1.14.1."
  }
}

variable "enable_ssh_from_tailscale" {
  description = "Allow SSH to the Tailscale router from tailscale_allowed_cidrs."
  type        = bool
  default     = false
}

variable "tailscale_auth_key" {
  description = "Tailscale auth key used by the subnet router bootstrap script."
  type        = string
  default     = ""
  sensitive   = true
}

variable "tailscale_advertise_routes" {
  description = "Comma-separated CIDRs to advertise through the Tailscale router."
  type        = string
  default     = "10.0.0.0/16"
}

variable "tailscale_router_key_name" {
  description = "EC2 key pair name used for SSH access to the Tailscale router."
  type        = string
  default     = ""
}

variable "manage_tailscale_router_key_pair" {
  description = "Whether Terraform should manage/import the Tailscale router EC2 key pair in AWS."
  type        = bool
  default     = false
}

variable "tailscale_router_public_key_path" {
  description = "Path to the local public key file used when managing/importing the Tailscale router EC2 key pair."
  type        = string
  default     = ""
}

variable "tailscale_router_private_ip" {
  description = "Optional static private IPv4 for the Tailscale router in the selected private subnet."
  type        = string
  default     = ""
}

variable "tailscale_router_hostname" {
  description = "Hostname used by tailscale up for the subnet router node."
  type        = string
  default     = "talos-prod-tailscale-router"
}