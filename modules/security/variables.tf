variable "name" {
  description = "Prefix for resource names (the cluster name)."
  type        = string
}

variable "vpc_id" {
  description = "VPC the security groups belong to."
  type        = string
}

variable "vpc_cidr_block" {
  description = "VPC CIDR. Egress to it is allowed (VPC resolver, intra-VPC traffic)."
  type        = string
}
