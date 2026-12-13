# CLAUDE.md

Guidance for Claude (and other agents) working in this repository.

## What this project is

Terraform that provisions a **self-managed Talos Linux Kubernetes control plane on AWS EC2** (us-west-2), reachable only over a **Tailscale subnet router**, and bootstraps the cluster with the `siderolabs/talos` Terraform provider. Output is a working control plane plus `talosconfig`/`kubeconfig` written to `enviroments/<env>/credentials/`.

Goal: **production-grade**. Nothing is deployed yet (2026-09-23).

Scope today: VPC, fck-nat, security groups/IAM, control plane EC2 (on-demand), Tailscale router, Talos bootstrap. The Kubernetes API endpoint is a private DNS name (`api.<cluster_name>.internal`, ADR 008), not a load balancer. **No worker nodes, no cloud-controller-manager, no CI.** Planned: workers provisioned by **Karpenter** (which also decides worker purchase options), **Cilium** as CNI.

Detailed docs:
- `docs/architecture.md` — how the system actually works
- `docs/development.md` — workflow and commands
- `docs/decisions/` — ADRs (001–006 were reconstructed from existing code; 006 is superseded)
- `docs/baseline-assessment.md` — known debt, risks, open questions (2026-09-23)

## Layout

- `enviroments/{dev,prod}/` — root modules; **run Terraform from here**. (Directory name is misspelled; it is load-bearing — state and credentials live inside it. Do not rename without a planned state move.)
- `modules/network` — VPC, public/private subnets, route tables, IGW
- `modules/security` — SGs (control plane, worker, tailscale router), shared EC2 IAM role/profile
- `modules/compute` — Talos control plane EC2 instances
- `modules/vpn-tailscale` — Tailscale subnet router EC2 + user-data template
- `modules/private-dns` — Route 53 private zone + `api` record (cluster endpoint)
- `modules/talos-bootstrap` — Talos secrets, machine config apply, bootstrap, kubeconfig, local credential files
- `enviroments/<env>/providers.tf` + `.terraform.lock.hcl` — provider pins and region, per environment (Terraform only reads `.tf` files in the directory it runs from, so there is deliberately no repo-root provider file). Keep both envs' copies identical.

## Manual steps the owner does outside Terraform

- Tailscale: ACL tag `tag:aws-vpc-router`, route approval, and **split DNS** for `<cluster_name>.internal` → VPC base + 2 (values from `terraform output tailscale_split_dns`). Remind the owner when a change touches the cluster name, VPC CIDR or DNS. Planned: automate with the `tailscale/tailscale` provider.

## Commands

```bash
terraform fmt -recursive                         # format (run from repo root)
# owner only — deployment is manual:
# cd enviroments/<env> && terraform init && terraform plan && terraform apply
```

To validate without touching a real environment directory, copy the working tree to a scratch dir (`tar --exclude=.git -cf - . | tar -x -C <dir>`) and run `terraform init -backend=false && terraform validate` there. There are no tests, no linter config, and no CI.

## Conventions

- One resource concern per file (`ec2.tf`, `iam.tf`, `sg-rules-ingress.tf`, …) plus `variables.tf`, `outputs.tf`, `locals.tf`.
- Module names in env roots use kebab-case (`talos-cp`, `tailscale-vpn-router`); resources use snake_case.
- Every variable has a `description` and `type`; add `validation` blocks for invariants.
- Optional strings default to `""` and are converted to `null` at use (`var.x != "" ? var.x : null`).
- Environment differences live in `locals.tf` (sizing, HA) and variable defaults. `dev` and `prod` `main.tf` are intentionally near-identical copies (ADR 004): when changing wiring, change **both** and diff them.
- Prefer `aws_security_group_rule` resources in the existing files over inline SG rules (mixing styles causes perpetual diffs).

## Hard rules

- **Deployment is always done by the owner.** Never run `terraform apply`, `destroy`, `import`, `state rm/mv`, `taint`, or `init -migrate-state`. Make the change, validate it, and tell the owner what to test. `plan` only if asked.
- Never run `terraform init` inside `enviroments/<env>/` (it creates local `.terraform/` there); validate from a scratch copy instead. Regenerate lock files there too: `terraform providers lock -platform=linux_amd64 -platform=darwin_arm64 -platform=darwin_amd64`, then copy `.terraform.lock.hcl` back.
- Never print or commit secrets: `terraform.tfvars`, `*.tfstate`, `credentials/`, Tailscale auth keys, `terraform output` of `talosconfig`/`kubeconfig_raw`.
- State files contain the cluster PKI (Talos machine secrets). Never delete or overwrite them.
- Before changing anything that forces EC2 replacement (`subnet_id`, `private_ip`, market options, `user_data` on CP nodes) or `talos_machine_secrets`, call out the blast radius: replacing control plane nodes can destroy etcd. `ami` is ignored on CP and router instances by design — Talos upgrades go through `talosctl upgrade`, not Terraform.
- Do not add providers, external modules, or tools without explaining why; pin versions when you do.
- Do not force-push or rewrite history.

## How to work here

- Small, obvious edits: just do them, then `fmt` + `validate` both environments.
- Substantial changes (new module, state/backend changes, networking/security model, anything touching live resources): investigate → explain findings and tradeoffs → propose a plan with affected files → wait for approval.
- When a change alters architecture, update `docs/architecture.md`; when it reflects a significant choice, add an ADR in `docs/decisions/` (next number, same template).
- The owner is using this project to learn infrastructure and architecture. When introducing or touching Talos, Tailscale, AWS networking, or Terraform patterns, explain what problem it solves, why it fits here, the alternatives, and the tradeoffs — briefly, anchored in the actual code.
- Distinguish verified behavior (read the code / ran the command) from assumptions in explanations.
