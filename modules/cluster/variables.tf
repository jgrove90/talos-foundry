variable "cluster_name" {
  description = "Cluster name. Prefixes every resource and names the private DNS zone (<cluster_name>.internal)."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,30}[a-z0-9]$", var.cluster_name))
    error_message = "cluster_name must be 3-32 lowercase letters, digits or hyphens, starting with a letter."
  }
}

variable "vpc_cidr_block" {
  description = "VPC CIDR, /16 to /20. Must not overlap the pod (10.244.0.0/16) or service (10.96.0.0/12) ranges, or your tailnet's other subnet routes."
  type        = string

  validation {
    condition = (
      can(cidrhost(var.vpc_cidr_block, 0)) &&
      tonumber(split("/", var.vpc_cidr_block)[1]) >= 16 &&
      tonumber(split("/", var.vpc_cidr_block)[1]) <= 20
    )
    error_message = "vpc_cidr_block must be an IPv4 CIDR between /16 and /20."
  }
}

variable "high_availability" {
  description = "true: 3 AZs, 3 control plane nodes, NAT per AZ, 2 Tailscale routers. false: one of each."
  type        = bool
}

variable "talos_version" {
  description = "Talos release (vX.Y.Z). Selects the AMI for new nodes; its vX.Y prefix is the machine config contract."
  type        = string

  validation {
    condition     = can(regex("^v[0-9]+\\.[0-9]+\\.[0-9]+$", var.talos_version))
    error_message = "talos_version must be a full release version such as v1.14.8."
  }
}

variable "kubernetes_version" {
  description = "Kubernetes version (X.Y.Z, no v). Must be supported by both Talos and the Cilium version."
  type        = string

  validation {
    condition     = can(regex("^[0-9]+\\.[0-9]+\\.[0-9]+$", var.kubernetes_version))
    error_message = "kubernetes_version must look like 1.36.8 (no leading v)."
  }
}

variable "cilium_version" {
  description = "Cilium chart version (X.Y.Z)."
  type        = string

  validation {
    condition     = can(regex("^[0-9]+\\.[0-9]+\\.[0-9]+$", var.cilium_version))
    error_message = "cilium_version must look like 1.20.5."
  }
}

variable "credentials_dir" {
  description = "Directory where talosconfig and kubeconfig are written."
  type        = string
}
