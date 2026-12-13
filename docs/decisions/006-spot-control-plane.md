# ADR 006: Spot instances for control plane nodes

## Status

Superseded (2026-09-23). Spot was only used to keep costs down while testing the infrastructure. Control plane nodes now run on-demand in both environments (`use_spot = false`). Worker purchase options (spot vs on-demand) will be decided by Karpenter. The module keeps its `use_spot` input.

## Context

Both environments set `use_spot = true` in `locals.tf`. `modules/compute` requests one-time spot instances.

## Decision

Run control plane nodes on one-time EC2 spot capacity in dev and prod.

## Alternatives Considered

- **On-demand**: ~3× the price, no interruptions.
- **Persistent spot with `stop` interruption behaviour**: instance and EBS survive interruption and restart when capacity returns.
- **Spot for dev, on-demand (or reserved/savings plan) for prod.**

## Rationale

Cost: t3.medium spot is a fraction of on-demand, which matters for a personal/learning cluster.

## Consequences

- With `one-time` spot, an interruption **terminates** the instance and its root volume — that node's etcd member is gone.
- Dev (1 node): an interruption destroys the cluster.
- Prod (3 nodes): tolerates one interruption; two simultaneous interruptions (plausible — same instance type and region) lose etcd quorum. If the bootstrap node is lost, the cluster endpoint disappears.
- Recovery requires `terraform apply` plus Talos-level etcd member cleanup; no runbook exists yet.

## Date

2026-05-18
