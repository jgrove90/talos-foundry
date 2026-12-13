# ADR 001: Self-managed Talos Linux on EC2 instead of a managed Kubernetes service

## Status

Accepted (documented retroactively; rationale inferred)

## Context

The project needs a Kubernetes control plane on AWS. The repo name and every module point at Talos Linux, an immutable, API-managed OS built only to run Kubernetes (no SSH, no shell, no package manager; configured entirely through a declarative machine config over a gRPC API on port 50000).

## Decision

Run Talos Linux control plane nodes as plain EC2 instances launched from Sidero Labs' official AMIs, managed by Terraform.

## Alternatives Considered

- **EKS**: AWS runs the control plane; ~$73/month per cluster for the control plane alone, less control over components, tighter AWS coupling.
- **kubeadm on a general-purpose distro**: full control, but you own OS patching, SSH hardening and drift.
- **k3s / RKE2**: lighter, simpler, but mutable OS underneath.
- **Omni (Sidero's hosted Talos management)**: less Terraform code, adds a paid SaaS dependency.

## Rationale

Talos gives an immutable, minimal attack surface and a declarative config model that fits Terraform. Self-managing avoids the EKS control-plane fee and teaches how Kubernetes is actually assembled — consistent with the project's learning goal.

## Consequences

- You own etcd health, backups, upgrades (`talosctl upgrade`, `talosctl upgrade-k8s`) and certificate lifetimes.
- No AWS integration out of the box (no cloud-controller-manager, EBS CSI, or LoadBalancer Services) until added.
- The Talos AMI version and the `talos_version` config contract must be kept compatible manually.
- Nodes boot into maintenance mode until configured; the bootstrap path (ADR 005) is therefore on the critical path.

## Date

2026-04-26
