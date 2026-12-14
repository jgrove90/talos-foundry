# ADR 005: Bootstrap Talos from Terraform with the Talos provider

## Status

Accepted (documented retroactively; rationale inferred)

## Context

Talos nodes launched without user data boot into maintenance mode. Someone must generate cluster secrets, apply machine config to each node, and run the one-time etcd bootstrap.

## Decision

`modules/talos-bootstrap` uses the `siderolabs/talos` provider to generate secrets (`talos_machine_secrets`), render config, apply it over the network to each node, bootstrap the first node, and retrieve kubeconfig — all in the same `apply` that creates the instances. Credentials are written to `enviroments/<env>/credentials/`.

## Alternatives Considered

- **Pass machine config as EC2 user data**: nodes configure themselves on boot and Terraform does not need network reachability; only the one-time `bootstrap` call still needs the API. Config (with secrets) then sits in EC2 user data.
- **Manual `talosctl gen config` / `apply-config` / `bootstrap`**: simple and transparent, but not reproducible or tracked.
- **Omni** or Cluster API: more automation, more moving parts.

## Rationale

Keeps the whole cluster lifecycle in one tool and one state file, and keeps secrets out of instance metadata.

## Consequences

- Terraform must reach private node IPs during apply, which makes the Tailscale router part of the deploy path (ADR 002).
- Cluster PKI lives only in Terraform state — state is now critical, irreplaceable data.
- `cluster_endpoint` defaults to the bootstrap node's IP, making that node a single point of failure for API access.
- Provider upgrades can change rendered config (e.g. default Kubernetes version), which `apply_mode = auto` pushes to nodes.

## Date

2026-05-04
