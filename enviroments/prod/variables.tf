# The only differences between dev and prod are the defaults of cluster_name
# and high_availability. Everything else lives in modules/cluster.

variable "cluster_name" {
  description = "Cluster name; prefixes all resources and names the private DNS zone."
  type        = string
  default     = "talos-prod"
}

variable "high_availability" {
  description = "true: 3 AZs, 3 control plane nodes, NAT per AZ, 2 Tailscale routers. false: one of each."
  type        = bool
  default     = true
}

variable "vpc_cidr_block" {
  description = "VPC CIDR, /16 to /20. Set in terraform.tfvars."
  type        = string
}

variable "aws_profile" {
  description = "AWS CLI profile used for AWS API calls (not for the state backend)."
  type        = string
  default     = "default"
}

variable "tags" {
  description = "Extra tags for every AWS resource."
  type        = map(string)
  default     = {}
}

# Versions. Upgrade running clusters with talosctl first, then update these to
# match (ADR 007, ADR 009). Kubernetes stays on 1.36 until Cilium supports 1.37.
variable "talos_version" {
  description = "Talos release (vX.Y.Z)."
  type        = string
  default     = "v1.14.8"
}

variable "kubernetes_version" {
  description = "Kubernetes version (X.Y.Z)."
  type        = string
  default     = "1.36.8"
}

variable "cilium_version" {
  description = "Cilium chart version (X.Y.Z)."
  type        = string
  default     = "1.20.5"
}
