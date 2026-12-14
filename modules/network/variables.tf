variable "name" {
  description = "Prefix for resource names (the cluster name)."
  type        = string
}

variable "cidr_block" {
  description = "VPC CIDR. Public subnets are /24s at index 0..n, private subnets at index 10..n+10."
  type        = string
}

variable "az_count" {
  description = "Number of availability zones to use: 1 (no HA) or 3 (HA)."
  type        = number

  validation {
    condition     = contains([1, 3], var.az_count)
    error_message = "az_count must be 1 or 3."
  }
}
