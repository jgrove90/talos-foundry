locals {
  # Cilium traffic between nodes in different security groups (ADR 009).
  # Within a group, the "all from self" rules already cover it.
  # For ICMP, from_port is the ICMP type (8 = echo request) and to_port the code.
  cilium_ports = {
    vxlan  = { protocol = "udp", from_port = 8472, to_port = 8472, description = "Cilium VXLAN overlay" }
    health = { protocol = "tcp", from_port = 4240, to_port = 4240, description = "Cilium health checks" }
    hubble = { protocol = "tcp", from_port = 4244, to_port = 4244, description = "Hubble peer service" }
    icmp   = { protocol = "icmp", from_port = 8, to_port = 0, description = "Cilium health ICMP echo" }
  }

  # Egress shared by every group: HTTPS anywhere (image pulls, Talos discovery,
  # package repos, AWS APIs) and anything inside the VPC (VPC resolver, nodes).
  # NTP needs no rule: Talos and AL2023 use Amazon Time Sync (169.254.169.123),
  # which security groups do not filter.
  node_security_groups = {
    control_plane    = aws_security_group.control_plane.id
    worker           = aws_security_group.worker.id
    tailscale_router = aws_security_group.tailscale_router.id
  }
}
