locals {
  tag       = "tag:aws-vpc-router"
  hostnames = [for i in range(var.router_count) : "${var.name}-router-${i}"]
}

# One single-use, pre-authorized key per router. It is spent when the router
# joins, so the copy left in state and user data is worthless afterwards.
# "never" stops Terraform from minting a new key (and changing user data)
# every time the old one expires.
resource "tailscale_tailnet_key" "router" {
  count = var.router_count

  reusable            = false
  ephemeral           = false
  preauthorized       = true
  expiry              = 3600
  tags                = [local.tag]
  recreate_if_invalid = "never"
}

# Waits until the router has joined the tailnet. depends_on defers the read
# to apply time whenever the instance is being created or replaced.
data "tailscale_device" "router" {
  count = var.router_count

  hostname = local.hostnames[count.index]
  wait_for = "10m" # literal: the provider validates it before variables are known

  depends_on = [aws_instance.router]
}

# Approves the advertised VPC route. This is also the readiness signal the
# Talos bootstrap waits on (output "routes_approved").
resource "tailscale_device_subnet_routes" "router" {
  count = var.router_count

  device_id = data.tailscale_device.router[count.index].node_id
  routes    = [var.vpc_cidr_block]
}

# Tailnet clients resolve the private zone (api.<cluster>.internal) through
# the VPC resolver at VPC base + 2, reached via the subnet route.
resource "tailscale_dns_split_nameservers" "cluster" {
  domain      = var.split_dns_domain
  nameservers = [cidrhost(var.vpc_cidr_block, 2)]
}
