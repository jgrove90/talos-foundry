# ADR 004: Separate, duplicated root module per environment

## Status

Accepted (documented retroactively; rationale partially stated in code). Amended by ADR 010: both environments call one `modules/cluster` and differ only in defaults (`cluster_name`, `high_availability`) and state key; the duplicated wiring is gone.

## Context

Dev and prod need the same shape with different sizing and security posture, and must never share state.

## Decision

Each environment is its own Terraform root module under `enviroments/<env>/` with its own backend, `data.tf`, `locals.tf`, `variables.tf`, `main.tf` and `outputs.tf`. Module wiring is copied between them. `enviroments/prod/data.tf` states the intent: *"Keep this in each environment directory to avoid hidden cross-folder coupling."*

## Alternatives Considered

- **Terraform workspaces** on one root: less duplication, but a single backend config and easy to apply to the wrong workspace.
- **One shared root "stack" module called by thin env wrappers**: removes duplication while keeping separate state; adds one indirection layer.
- **Terragrunt**: DRY backends and inputs; adds a tool.

## Rationale

Explicit per-environment files are easy to read and reason about, keep state fully isolated, and avoid extra tooling.

## Consequences

- `main.tf`, `data.tf`, `outputs.tf` are near-identical copies; every wiring change must be made twice. They already drift in variable defaults (e.g. `tailscale_auth_key` required in dev, `""` in prod).
- A root-level `providers.tf` does not apply to either environment; provider configuration must live in (or be symlinked into) each environment directory.
- Consider a shared stack module if a third environment appears or drift becomes a problem.

## Date

2026-05-18
