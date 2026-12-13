# ADR 002: Private-only nodes reached through a Tailscale subnet router

## Status

Accepted (documented retroactively; rationale inferred). Amended by ADR 010: the router is now set up through the Tailscale Terraform provider (single-use keys, route approval, split DNS), with 2 routers in HA mode and SSM instead of SSH.

## Context

Talos is administered only through its API (50000) and Kubernetes through 6443. Exposing either to the internet is a significant risk, but both Terraform (during bootstrap) and operators need to reach them.

## Decision

Put all nodes in private subnets without public IPs. Run a small Amazon Linux instance in a private subnet that joins the operator's tailnet with a pre-authorized auth key and advertises the VPC CIDR as a subnet route (`modules/vpn-tailscale`). Security groups admit Talos/Kubernetes API traffic from the router's security group.

## Alternatives Considered

- **Public IPs + CIDR allowlists**: simplest; exposes management APIs to the internet and breaks with dynamic home IPs.
- **Bastion host with SSH tunnels**: needs a public IP and SSH key management; awkward for gRPC/HTTPS tooling.
- **AWS Client VPN**: managed, but ~$0.10/hr per association plus per-connection fees; heavier certificate setup.
- **SSM port forwarding**: no public IP, but per-port sessions and Talos nodes cannot run the SSM agent (would have to go via another instance anyway).
- **Tailscale on the nodes themselves** (Talos system extension): removes the router SPOF, but requires custom Talos images and ties node identity to the tailnet.

## Rationale

Tailscale gives WireGuard-based access with no inbound ports open in AWS (the router only makes outbound connections through NAT) and works the same for a human operator and for Terraform.

## Consequences

- The router is a single point of failure for administrative access and for every Terraform apply that touches Talos resources.
- A Tailscale auth key ends up in EC2 user data and Terraform state.
- The tailnet ACL must permit `tag:aws-vpc-router`, and route approval may be manual.
- Subnet-routed traffic is SNATed to the router's IP, so SG rules must reference the router SG (the `100.64.0.0/10` rules do not match this traffic).
- Router outbound needs NAT, so it depends on fck-nat being up at first boot.

## Date

2026-04-26
