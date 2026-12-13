# ADR 008: Private DNS name as the Kubernetes cluster endpoint

## Status

Accepted (implemented 2026-09-24, not yet deployed)

## Context

Talos writes the cluster endpoint into every node's machine config, into every worker join config (including future Karpenter nodes), into `kubeconfig`, and into the API server certificate. Today `modules/talos-bootstrap/locals.tf` sets it to `https://<sort(control_plane_ips)[0]>:6443`, so one node's IP is the cluster's API address.

- If that node dies, new nodes cannot join and external clients lose the API. Running nodes are fine because KubePrism (on by default in Talos 1.14, `localhost:7445`) balances across all control planes it discovers.
- A replacement node usually gets a new IP. If the endpoint is an IP, every config would have to be rewritten.
- The endpoint is effectively fixed at first deploy. Nothing is deployed yet (2026-09-23), so this is the cheap moment to change it.

The target is production-grade. Workers will come from Karpenter, and Cilium will be the CNI.

## Decision

Use a DNS name in a Route 53 **private hosted zone** as the cluster endpoint:

- Zone `<cluster_name>.internal` (e.g. `talos-prod.internal`), associated with the environment's VPC. `.internal` is reserved for private use, so it will never clash with a public domain.
- A record `api.<zone>` with one A value per control plane private IP and TTL 60, kept in sync by Terraform from `module.talos-cp.control_plane_private_ips`.
- `cluster_endpoint = "https://api.<zone>:6443"` passed to `modules/talos-bootstrap`. The module already has a `cluster_endpoint` input, so the IP fallback stays for anyone who leaves it empty.
- `talosconfig` endpoints become **all** control plane IPs instead of only the bootstrap node, because `talosctl` fails over between endpoints on its own. Using the DNS name for `talosctl` would require adding it to `machine.certSANs`, since Talos does not add the cluster endpoint to the Talos API certificate. Using IPs avoids that patch.
- Operator workstations resolve the zone through **Tailscale split DNS**: nameserver = the VPC resolver (VPC CIDR base + 2, e.g. `10.20.0.2`), limited to the `<cluster_name>.internal` domain. This works without a Route 53 Resolver inbound endpoint, because the subnet router SNATs queries so they reach the resolver from an in-VPC address. It is a one-time manual tailnet setting, like the existing ACL tag and route approval.

Terraform itself never uses the name: all Talos provider operations target node IPs. So `terraform apply` does not depend on split DNS.

## Alternatives Considered

| Option | Why not (now) |
|---|---|
| Keep the bootstrap node IP | Single point of failure baked into every config; replacing CP-0 means re-rendering everything. |
| AWS NLB | ~$16–20/mo for health-checked failover that only external clients would use. It can be added behind the same DNS name later without changing certificates. |
| HAProxy on EC2 (fck-nat style) | A single-AZ, self-healing instance in front of a 3-AZ control plane is less available than what it fronts, and it's one more server to patch. |
| keepalived / Talos shared VIP | Relies on layer-2 failover, which AWS VPCs don't support. |
| Route 53 Resolver inbound endpoint for workstation DNS | ~$180/mo (2 ENIs), unnecessary given subnet-router SNAT. |
| Manage Tailscale split DNS with the `tailscale/tailscale` Terraform provider | Adds a provider and a Tailscale API credential to state. Worth doing later if tailnet ACLs, tags and auto-approvers also move into code. |

## Rationale

A DNS name separates "where is the API" from "which instances exist". It costs about $0.50/month, adds no server to run, fits the private, Tailscale-only access model (ADR 002), and leaves room for an NLB later. KubePrism already covers in-cluster failover, so the endpoint mainly needs to be *stable*, not load-balanced.

## Consequences

- Replacing any control plane node means one `terraform apply` updates the A record. No certificate or config rewrite is needed.
- DNS has no health checks. Until the next apply, the record can include a dead IP. Go clients (`kubectl`, Terraform providers) try the next address, and nodes use KubePrism.
- `kubectl` from a workstation requires Tailscale split DNS (and `--accept-dns` on Linux clients).
- dev and prod may share a VPC CIDR only because the owner deploys one environment at a time (decision 2026-09-24). If both ever run at once on the same tailnet, give them different CIDRs: overlapping advertised routes and resolver IPs would conflict.
- Split DNS is a **manual** tailnet step for now. The plan is to automate it later with the `tailscale/tailscale` Terraform provider, together with ACL tags and route auto-approval. The environment output `tailscale_split_dns` prints the exact values to enter.
- Follow-up, not in scope: the bootstrap node is still chosen by `sort(ips)[0]`. If CP-0 is replaced, `talos_machine_bootstrap` may target a different node on a running cluster (assessment P5).

## Date

2026-09-24
