# Architectural Decision Records

One file per significant decision, numbered sequentially (`NNN-short-title.md`), using the template in `000-template.md`.

ADRs 001–006 were written on 2026-09-23 by reading the existing code. They record decisions that were already made; the **Context** and **Rationale** sections are inferred from the implementation and should be corrected by the owner where the inference is wrong. The **Date** is the commit where the decision first appears.

| # | Decision |
|---|---|
| 001 | Self-managed Talos Linux on EC2 instead of a managed Kubernetes service |
| 002 | Private-only nodes reached through a Tailscale subnet router |
| 003 | fck-nat instance instead of AWS NAT Gateway |
| 004 | Separate, duplicated root module per environment |
| 005 | Bootstrap Talos from Terraform with the Talos provider |
| 006 | Spot instances for control plane nodes (superseded) |
| 007 | Pin the Talos release; upgrade nodes in place |
| 008 | Private DNS name as the Kubernetes cluster endpoint |
| 009 | Cilium as CNI via Talos inline manifests (accepted via 010) |
| 010 | Simplified deployment model: strict SGs only, one HA switch, Tailscale provider, Cilium, RustFS state, Makefile |
| 011 | Worker nodes from Karpenter (on the control plane), with the AWS cloud-controller-manager |
