resource "aws_security_group_rule" "https_egress" {
  for_each = local.node_security_groups

  description       = "HTTPS to anywhere"
  type              = "egress"
  protocol          = "tcp"
  from_port         = 443
  to_port           = 443
  security_group_id = each.value
  cidr_blocks       = ["0.0.0.0/0"]
}

resource "aws_security_group_rule" "vpc_egress" {
  for_each = local.node_security_groups

  description       = "All traffic inside the VPC"
  type              = "egress"
  protocol          = "-1"
  from_port         = 0
  to_port           = 0
  security_group_id = each.value
  cidr_blocks       = [var.vpc_cidr_block]
}

# Lets Tailscale build direct WireGuard connections. Without these, traffic
# still works but is relayed through Tailscale's DERP servers over 443.
resource "aws_security_group_rule" "router_wireguard_egress" {
  description       = "Tailscale WireGuard (direct connections)"
  type              = "egress"
  protocol          = "udp"
  from_port         = 41641
  to_port           = 41641
  security_group_id = aws_security_group.tailscale_router.id
  cidr_blocks       = ["0.0.0.0/0"]
}

resource "aws_security_group_rule" "router_stun_egress" {
  description       = "Tailscale STUN (NAT traversal)"
  type              = "egress"
  protocol          = "udp"
  from_port         = 3478
  to_port           = 3478
  security_group_id = aws_security_group.tailscale_router.id
  cidr_blocks       = ["0.0.0.0/0"]
}
