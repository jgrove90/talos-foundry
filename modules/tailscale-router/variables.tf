variable "name" {
  description = "Prefix for resource names and Tailscale hostnames (the cluster name)."
  type        = string
}

variable "router_count" {
  description = "Number of subnet routers: 1 (no HA) or 2 (HA, in different AZs; Tailscale fails over between them)."
  type        = number

  validation {
    condition     = contains([1, 2], var.router_count)
    error_message = "router_count must be 1 or 2."
  }
}

variable "subnet_ids" {
  description = "Private subnets. Router i goes into subnet i."
  type        = list(string)
}

variable "vpc_cidr_block" {
  description = "VPC CIDR, advertised to the tailnet as a subnet route."
  type        = string
}

variable "security_group_id" {
  description = "Router security group."
  type        = string
}

variable "ami_id" {
  description = "Amazon Linux 2023 AMI for new routers. Ignored on existing ones."
  type        = string
}

variable "instance_type" {
  description = "EC2 instance type for the routers."
  type        = string
  default     = "t3.micro"
}

variable "split_dns_domain" {
  description = "Domain the tailnet resolves through the VPC resolver (the private zone, e.g. talos-prod.internal)."
  type        = string
}
