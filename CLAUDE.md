# CLAUDE.md

Guidance for Claude (and other agents) working in this repository.

## What this project is

Terraform that provisions a **self-managed Talos Linux Kubernetes control plane on AWS EC2** (us-west-2), reachable only over a **Tailscale subnet router**, and bootstraps the cluster with the `siderolabs/talos` Terraform provider. Output is a working control plane plus `talosconfig`/`kubeconfig` written to `enviroments/<env>/credentials/`.

Goal: **production-grade**. dev is deployed (non-HA, 2026-12-13); prod is not. State is real now: see Hard rules. The current design is ADR 010 (simplified deployment model).

Scope today: VPC + fck-nat per AZ, strict security groups (the only mode), Talos control plane EC2, Tailscale subnet routers managed with the Tailscale provider, private DNS API endpoint (`api.<cluster_name>.internal`, ADR 008), Cilium as CNI and kube-proxy replacement (Talos inline manifest, ADR 009), Talos bootstrap. One user choice: `high_availability`. State: S3 backend on the owner's TrueNAS (RustFS). AWS cloud-controller-manager (ADR 011 phase 1, deployed on dev). Worker nodes from **Karpenter** on the control plane (ADR 011 phase 2, implemented, not yet deployed). **No CI.**

Detailed docs:
- `docs/architecture.md` — how the system actually works
- `docs/development.md` — workflow and commands
- `docs/decisions/` — ADRs (001–006 were reconstructed from existing code; 006 is superseded; 010 is the current design)
- `docs/baseline-assessment.md` — known debt, risks, open questions (2026-09-23)

## Layout

- `Makefile` — all everyday commands (`make help`). `env.sh` (gitignored; template `env.sh.example`) holds the state backend keys and the Tailscale OAuth client and is loaded only inside make recipes.
- `enviroments/{dev,prod}/` — thin root modules (backend, providers, one `module "cluster"`, outputs). Identical except `cluster_name`/`high_availability` defaults and the backend `key`. (Directory name is misspelled; credentials are written inside it and the Makefile uses the path. Do not rename casually.)
- `modules/cluster` — composition; HA locals; AMI lookups; control plane IAM role
- `modules/network` — VPC, subnets, IGW, route tables, fck-nat per AZ
- `modules/security` — strict SGs (control plane, worker, tailscale router)
- `modules/compute` — Talos control plane EC2 instances
- `modules/tailscale-router` — router EC2 + IAM (SSM), Tailscale keys, device wait, route approval, split DNS
- `modules/private-dns` — Route 53 private zone + `api` record (cluster endpoint)
- `modules/cilium` — renders the Cilium chart into a Talos 1.14 multi-document patch
- `modules/aws-ccm` — renders the AWS cloud-controller-manager chart (node patch + manifest patch) and its IAM policy
- `modules/karpenter` — Karpenter chart + EC2NodeClass/NodePool as inline manifests, worker patch, worker role, controller policy, interruption queue
- `modules/talos-bootstrap` — Talos secrets, machine config apply, bootstrap, kubeconfig, local credential files
- `enviroments/<env>/providers.tf` + `.terraform.lock.hcl` — provider pins and config, per environment. Keep both envs' copies identical.

## Manual steps the owner does outside Terraform

- Tailscale, once per tailnet: `tagOwners` entry for `tag:aws-vpc-router`, a grant letting the owner's devices reach the VPC CIDR (unless the policy is still allow-all), and an OAuth client (scopes `auth_keys` tagged, `devices:core:read`, `devices:routes`, `dns`). Route approval and split DNS are Terraform-managed now. Terraform deliberately does not manage the policy file (`tailscale_acl` would overwrite the whole thing).
- When a router is replaced: delete the stale device in the Tailscale console.
- `env.sh`, AWS profile, TrueNAS/RustFS bucket.

## Commands

```bash
make fmt          # format
make validate     # fmt-check + validate both envs in a scratch copy (no backend, no credentials)
make lock         # regenerate both lock files in a scratch copy
# owner only: make init|plan|apply|destroy ENV=<env>
```

Agents may run `fmt`, `fmt-check`, `validate`, `lock`. To check the Cilium patch, render it locally in a throwaway root (see docs/development.md) and run `talosctl validate --mode cloud --strict`. There are no tests, no linter config, and no CI.

## Conventions

- One resource concern per file (`ec2.tf`, `iam.tf`, `sg-rules-ingress.tf`, …) plus `variables.tf`, `outputs.tf`, `locals.tf`.
- Module call names and resources use snake_case (`module "control_plane"`, `module "tailscale_router"`); module directories use kebab-case.
- Every variable has a `description` and `type`; add `validation` blocks for invariants.
- Prefer no option over an optional one (ADR 010): add a variable only when there is a real choice.
- Tags come from the AWS provider `default_tags`; don't merge tags in modules.
- Environment differences are only variable defaults (`cluster_name`, `high_availability`) and the backend key. HA-derived sizing lives in `modules/cluster/locals.tf`. Wiring changes go in `modules/cluster`; keep the env roots identical (`diff -r enviroments/dev enviroments/prod`).
- Prefer `aws_security_group_rule` resources in the existing files over inline SG rules (mixing styles causes perpetual diffs).

## Hard rules

- **Deployment is always done by the owner.** Never run `terraform apply`, `destroy`, `import`, `state rm/mv`, `taint`, or `init -migrate-state` against an environment, nor `make init|plan|apply|destroy|check|output` (they connect to the real state backend). Make the change, validate it, and tell the owner what to test. `plan` only if asked.
- Never run `terraform init` inside `enviroments/<env>/` (it creates local `.terraform/` there); use `make validate` / `make lock`, which work on a scratch copy.
- Never print or commit secrets: `env.sh` (print variable names only), `terraform.tfvars`, `*.tfstate`, `credentials/`, Tailscale keys/OAuth secrets, `terraform output` of `talosconfig`/`kubeconfig`.
- State files contain the cluster PKI (Talos machine secrets). Never delete or overwrite them.
- Before changing anything that forces EC2 replacement (`subnet_id`, AZ selection/count) or stops it (`instance_type`) or `talos_machine_secrets`, call out the blast radius: replacing control plane nodes can destroy etcd. `ami` is ignored on CP and router instances (and `user_data` on routers) by design — Talos upgrades go through `talosctl upgrade`, not Terraform.
- Do not add providers, external modules, or tools without explaining why; pin versions when you do.
- Do not force-push or rewrite history.

## How to work here

- Small, obvious edits: just do them, then `make validate`.
- Substantial changes (new module, state/backend changes, networking/security model, anything touching live resources): investigate → explain findings and tradeoffs → propose a plan with affected files → wait for approval.
- When a change alters architecture, update `docs/architecture.md`; when it reflects a significant choice, add an ADR in `docs/decisions/` (next number, same template).
- The owner is using this project to learn infrastructure and architecture. When introducing or touching Talos, Tailscale, AWS networking, or Terraform patterns, explain what problem it solves, why it fits here, the alternatives, and the tradeoffs — briefly, anchored in the actual code.
- Distinguish verified behavior (read the code / ran the command) from assumptions in explanations.
