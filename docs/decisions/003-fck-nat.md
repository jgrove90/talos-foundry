# ADR 003: fck-nat instance instead of AWS NAT Gateway

## Status

Accepted (documented retroactively; rationale inferred)

## Context

Private nodes need outbound internet to pull container images and Talos components, and the Tailscale router needs it to reach Tailscale's coordination servers.

## Decision

Use the community module `RaJiska/terraform-aws-fck-nat` to run one NAT instance (t4g.micro, self-healing ASG of 1 by default) in the first public subnet, and point every private route table at it.

## Alternatives Considered

- **AWS NAT Gateway**: managed and highly available within an AZ; ~$32/month per gateway plus $0.045/GB processed — per AZ for proper HA.
- **Hand-rolled NAT instance**: same economics as fck-nat, more code to own.
- **No NAT / VPC endpoints + public ECR mirrors**: cheapest, but Talos and most images pull from public registries.

## Rationale

For a small, cost-sensitive cluster the NAT Gateway fixed cost dominates. fck-nat provides roughly the same function for a few dollars a month.

## Consequences

- One NAT in one AZ: losing that AZ or instance cuts egress for all AZs (ASG replacement takes minutes).
- Cross-AZ data charges for traffic from other AZs.
- Third-party module is currently referenced without a version pin, so behaviour can change on `terraform init`.
- The prod `main.tf` comment says "NAT gateway"; it is a NAT instance.

## Date

2026-04-26
