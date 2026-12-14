# ADR 007: Pin the Talos release; upgrade nodes in place

## Status

Accepted

## Context

The control plane AMI was chosen with `name = talos-*` and `most_recent = true`. On 2026-09-23 the newest matching image in us-west-2 was v1.14.1, and a week earlier it was v1.15.0-alpha.0. Meanwhile the machine config contract was fixed at `v1.12`. Changing `ami` on `aws_instance` forces replacement, so any new Sidero release would have made `plan` replace every control plane node, and their etcd data with them.

## Decision

- One environment variable, `talos_version` (full release, e.g. `v1.14.1`), selects the exact AMI name `talos-<version>-<region>-amd64`. Its `vX.Y` prefix becomes the machine config contract.
- `lifecycle { ignore_changes = [ami] }` on control plane instances (and on the Tailscale router, whose AL2023 AMI still floats).
- Running nodes are upgraded with `talosctl upgrade`. After that, `talos_version` is bumped so replacement nodes launch on the same version.
- The Talos Terraform provider is pinned exactly (0.12.0), and lock files are committed.

## Alternatives Considered

- **Pin only, no `ignore_changes`**: bumping the version would still replace all nodes at once.
- **`ignore_changes` only**: hides drift and still launches unpredictable versions for new nodes.
- **Hard-code an AMI ID**: exact, but region-specific and opaque in review.

## Rationale

This follows how Talos is designed to be operated: the OS is upgraded in place over its API, with a rolling, etcd-aware process. Terraform decides the version for *new* nodes only.

## Consequences

- `talos_version` in Terraform can lag behind the running cluster if someone forgets to bump it after an upgrade. Replacement nodes would then join on an older version.
- Default is v1.14.1 (owner's choice, 2026-09-23), the newest stable release. It matches the Talos provider 0.12.0, which is built on Talos machinery v1.14.0. Bump the provider and `talos_version` together when moving to a new minor version.
- Replacing the router to pick up a new AL2023 AMI is manual (`-replace`).

## Date

2026-09-23
