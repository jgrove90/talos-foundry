variable "name" {
  description = "Prefix for resource names (the cluster name)."
  type        = string
}

variable "subnet_ids" {
  description = "Private subnets. Node i goes into subnet i, so pass one subnet per node."
  type        = list(string)
}

variable "node_count" {
  description = "Number of control plane nodes: 1 (no HA) or 3 (HA, one per AZ)."
  type        = number

  validation {
    condition     = contains([1, 3], var.node_count)
    error_message = "node_count must be 1 or 3 (etcd needs an odd number; 3 survives one failure)."
  }
}

variable "instance_type" {
  description = "EC2 instance type for control plane nodes."
  type        = string
}

variable "ami_id" {
  description = "Talos AMI for new instances. Ignored on existing ones (upgrade with talosctl; ADR 007)."
  type        = string
}

variable "security_group_id" {
  description = "Control plane security group."
  type        = string
}

variable "iam_instance_profile" {
  description = "Instance profile name for control plane nodes (AWS CCM permissions)."
  type        = string
}
