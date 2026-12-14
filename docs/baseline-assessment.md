# Baseline Assessment — 2026-09-23

Snapshot at commit `c706de9`. Every `.tf` file was read. `terraform fmt -check` and `terraform validate` pass for both environments (run on a scratch copy). No `plan` was run (no credentials used, no state present in this checkout).

## Status updates

- **2026-09-23**: Owner confirmed the target is production-grade, nothing is deployed, workers will come from Karpenter (with Cilium as CNI), and control plane nodes should not use spot.
- **2026-09-23, fixed (not yet deployed or tested)**: D1/D2 (per-environment `providers.tf` + committed lock files), D3 (fck-nat `?ref=v1.6.1`), D4 (`credentials/` gitignored), D5 (Talos pinned via `talos_version`; `ignore_changes = [ami]` on CP and router; see ADR 007), spot turned off for the control plane (ADR 006 superseded). Improvements 1–5 below are done.
- **2026-09-24, fixed (not yet deployed)**: D6. The cluster endpoint is now `api.<cluster_name>.internal` in a Route 53 private zone (ADR 008), and `talosconfig` lists all control plane endpoints. Talos default set to v1.14.1.
- **2026-12-13, implemented (not deployed)**: ADR 010 (simplified deployment model) fixes D7 (duplicated env roots), D8 (router/NAT boot race and bootstrap race), the dead `100.64.0.0/10` rules, dev's `0.0.0.0/0` Talos API rule, the shared IAM role, the single NAT/router in HA, and the long-lived Tailscale auth key. State moved to remote S3 (RustFS on TrueNAS) with locking, which removes the "local state is the only copy" and "no locking" risks if the NAS is backed up. The rest of this document is the 2026-09-23 snapshot.

Labels: **Confirmed** = verified in code or by running Terraform. **Likely** = strong inference from documented tool behaviour, not exercised here. **Investigate** = not enough information.

## Architecture summary

Two Terraform root modules (dev, prod) build a private AWS VPC with a NAT instance, Talos Linux control plane EC2 instances, and a Tailscale subnet router. Terraform then connects to the nodes through Tailscale, configures Talos, bootstraps etcd, and writes admin credentials locally. See `architecture.md`.

## Repository map

| Path | Purpose |
|---|---|
| `enviroments/dev`, `enviroments/prod` | Root modules. Run Terraform here. Hold (gitignored) state and tfvars, and (not gitignored) `credentials/`. |
| `modules/network` | VPC, subnets, route tables, IGW. Only module with a README. |
| `modules/security` | SGs + rules, shared IAM role/profile. |
| `modules/compute` | Control plane instances. |
| `modules/vpn-tailscale` | Router instance, key pair, user-data template. |
| `modules/talos-bootstrap` | Talos secrets/config/bootstrap/credentials. |
| `providers.tf` | Provider pins + region — not loaded (see D1). |
| `README.md` | Operator quick start. Links use a different absolute path (`/home/jgrove/git/...`). |

## Major workflows

1. **Provision + bootstrap** — single `terraform apply` per environment (see `architecture.md` §Provisioning).
2. **Operator access** — workstation on tailnet → router → private IPs, using generated `talosconfig`/`kubeconfig`.
3. **Node replacement** — implicit: any change forcing `aws_instance` replacement or a spot interruption followed by `apply`. Not designed or documented.
4. **Upgrades** — none defined. Talos/K8s upgrades would be `talosctl` operations outside Terraform; AMI changes currently cause replacement instead.

## Technology stack

| Tech | Why it appears to be used |
|---|---|
| Terraform (HCL), AWS provider v6 | Declarative, reviewable infra. |
| Talos Linux + `siderolabs/talos` provider | Immutable, API-only Kubernetes OS; bootstrap from the same Terraform run. |
| Tailscale | Zero-inbound-port private access for operators and Terraform. |
| fck-nat | Cheap NAT for private subnets. |
| Amazon Linux 2023 | Router OS with SSM agent preinstalled. |
| EC2 spot | Cost. |

## Testing

Nothing is tested automatically. No `terraform test` files, no tflint/checkov/trivy config, no CI, no pre-commit. `fmt` and `validate` pass. Module `validation` blocks exist for subnet count, static IP count, and CP node count; a `precondition` guards the key pair.

## Technical debt

### Confirmed problems

| ID | Problem | Evidence |
|---|---|---|
| D1 | **Root `providers.tf` is never loaded.** Terraform only reads `.tf` files in the working directory (`enviroments/<env>`). The `aws ~> 6.0` and `talos 0.11.0-beta.2` pins and `region = "us-west-2"` have no effect. | `terraform init` installed talos **0.12.0**. Region comes from the operator's AWS profile (`us-west-2` on this machine) — anyone with a different default region deploys elsewhere. |
| D2 | No `.terraform.lock.hcl` committed; all providers float. | `git ls-files`. |
| D3 | fck-nat module sourced from git `main` with no `?ref=`. Upstream `main` last changed 2026-08-15, after this repo's last infra commit. | `enviroments/*/main.tf`. |
| D4 | `credentials/` is not gitignored; a `git add .` would commit cluster-admin kubeconfig and talosconfig. | `git check-ignore` returns nothing for `enviroments/*/credentials/*`. |
| D5 | AMI data sources use `most_recent`. A new Talos AMI release changes `ami` on every control plane instance, which forces replacement of **all** nodes in one apply → etcd loss. Same for the router (re-join with possibly expired auth key). | `enviroments/*/data.tf`, `modules/compute/ec2.tf`. |
| D6 | Kubernetes API endpoint is the bootstrap node's IP; no LB/VIP. Prod "HA" still has a single API endpoint. | `modules/talos-bootstrap/locals.tf:5`. |
| D7 | Dev/prod wiring duplicated and already drifting (`tailscale_auth_key` required vs `""`, `enable_ssh_from_tailscale` defaults, declaration order). | `diff` of env files. |
| D8 | Tailscale router install has no dependency on fck-nat and `curl … install.sh` has no retry under `set -e`; user data runs once. | `enviroments/*/main.tf` (no reference between modules), `tailscale-router-userdata.sh.tpl:25`. |
| D9 | Redundant/obsolete SG rules: `etcd_client`, `kube_scheduler` (10251), `kube_controller_manager` (10252), `talos_api_internal` are all subsumed by `cp_to_cp` (all traffic); 10251/10252 are pre-1.22 insecure ports no longer used. | `sg-rules-ingress.tf`. |
| D10 | Stale/misleading comments & docs: "NAT gateway" (it's an instance), "workers managed by Karpenter" (nothing exists), SSH var description references `tailscale_allowed_cidrs` (not an env var), README absolute links to another path. | various |
| D11 | Tagging inconsistent: compute and router modules add `Project/Environment/ManagedBy/Cluster`; network, security and fck-nat do not. | module `locals.tf` files |

### Potential problems

| ID | Problem | Why it's only potential |
|---|---|---|
| P1 | SG rules keyed on `100.64.0.0/10` probably never match: Tailscale Linux subnet routers SNAT by default, so node-side source IP is the router's VPC IP. Access works through the router-SG rules instead. SSH to the router over its tailnet IP never traverses the SG at all. | **Likely**; verify with VPC Flow Logs or by removing the rule in dev. |
| P2 | Prod `talos_api_allowed_cidrs = []` default produces an `aws_security_group_rule` with no source, which the AWS API rejects. | Plan/apply not run with that input. |
| P3 | Prod `tailscale_auth_key = ""` passes plan; router script exits, bootstrap then fails/hangs at apply time instead of plan time. | Code-path reading. |
| P4 | Floating Talos provider changes the default Kubernetes version in rendered config; `apply_mode = auto` would push it to nodes. | Depends on provider release notes; not exercised. |
| P5 | Replacing a control plane node without static IPs changes `sort()` order, possibly changing the bootstrap node, the cluster endpoint in config, and re-triggering `talos_machine_bootstrap` against a running cluster. | Not exercised; provider behaviour on replacement unverified. |
| P6 | `high_availability = true` creates subnets/route tables in all 4 us-west-2 AZs while only 3 are used. Harmless but wasteful; any AZ lacking capacity for t3.medium spot would only matter if CP count grows. | Cost/clarity only. |

### Areas requiring further investigation

- Does the Talos provider's `talos_machine_configuration_apply` retry long enough to cover Tailscale join + route approval on first apply?
- What time source do Talos AWS AMIs use, and does strict egress block it? (Amazon Time Sync at 169.254.169.123 is not SG-filtered; public NTP on UDP 123 would be.)
- Is any environment actually deployed right now, and where is its state? (No state in this checkout; README paths point to `/home/jgrove/git/talos-foundry`, which does not exist.)

## Risks

| Type | Risk | Status |
|---|---|---|
| Data loss | AMI drift replaces all control plane nodes (D5). | Confirmed mechanism |
| Data loss | One-time spot interruption terminates nodes; dev loses the whole cluster, prod loses quorum on 2 interruptions (ADR 006). | Confirmed config |
| Data loss | Local state is the only copy of the cluster PKI; no etcd backups. | Confirmed |
| Security | Credentials directory not gitignored (D4). | Confirmed |
| Security | Tailscale auth key in EC2 user data (readable via IMDS on the router and by anyone with `ec2:DescribeInstanceAttribute`) and in plaintext state. | Confirmed |
| Security | Dev allows Talos API 50000–50001 from `0.0.0.0/0`; nodes are private so exposure is the VPC + tailnet. Nodes in maintenance mode accept unauthenticated config until Terraform configures them. | Confirmed config; low practical exposure |
| Security | Unpinned third-party module and providers (D2, D3) — supply-chain and silent behaviour change. | Confirmed |
| Security | Shared IAM role for router and CP nodes; any future permissions for nodes (CCM, CSI) would also land on the router. | Confirmed design |
| Reliability | Single API endpoint (D6); single NAT in AZ 0; single Tailscale router in AZ 0. AZ-0 failure removes egress, admin access and the API endpoint. | Confirmed |
| Reliability | First-boot race between router and NAT (D8). | Likely |
| Operational | Region implicit (D1) — wrong-region deploys possible. | Confirmed |
| Operational | No remote state/locking; single operator only. README acknowledges. | Confirmed |
| Operational | No runbooks for node replacement, spot recovery, Talos/K8s upgrades, cert rotation, state recovery. | Confirmed |
| Maintainability | Duplicated env roots (D7), no CI/lint. | Confirmed |
| Performance | Tailscale traffic likely DERP-relayed (router has no inbound UDP; strict egress allows only TCP 80/443). Fine for admin traffic. | Likely |

## Architectural questions (for the owner)

1. Is prod meant to be production-grade, or "the HA configuration of a personal cluster"? This decides whether spot, single NAT, local state and a single API endpoint are acceptable.
2. How will workers be added — Karpenter (implies CCM + IAM + worker SG usage), a separate Terraform module, or static EC2?
3. Should the cluster get AWS integration (cloud-controller-manager, EBS CSI, AWS LB controller)?
4. Is the `100.64.0.0/10` rule set intentional (e.g. planned `--snat-subnet-routes=false`) or leftover?
5. Is the root `providers.tf` a leftover from an earlier single-root layout?
6. Where does any existing state live, and is anything currently deployed?

## Documentation gaps

- Tailscale ACL requirements (tagOwners, autoApprovers) — needed for first apply to succeed.
- Runbooks: spot interruption / node replacement, Talos + Kubernetes upgrades, etcd backup/restore, state backup.
- Module READMEs for all modules except network (network README is accurate).

---

# Proposed improvements

Ordered by value/risk ratio. None have been implemented.

### 1. Make provider configuration actually apply (D1, D2)

- **Problem / current behaviour:** Provider pins and region in root `providers.tf` are ignored; talos 0.12.0 and whatever region the shell has are used.
- **Why it matters:** Silent provider upgrades and wrong-region deploys; the file actively misleads readers.
- **Proposed solution:** Move `providers.tf` into each environment (`versions.tf` + `providers.tf`), or symlink the root file into both. Decide the intended talos version (0.11.0-beta.2 vs current stable) and pin it. Run `terraform init` and commit `.terraform.lock.hcl` for each env. Optionally `default_tags` in the AWS provider to fix D11.
- **Alternatives:** Symlinks (keeps one file; symlinks confuse some tooling/Windows). Region as a variable.
- **Tradeoffs:** Copies add one more duplicated file per env (consistent with ADR 004).
- **Risk:** Low, but if a deployed env was created with a different talos provider version, pinning to an older one may fail state decoding — check before pinning.
- **Complexity:** Small.

### 2. Gitignore credentials (D4)

- **Proposed solution:** Add `**/credentials/` to `.gitignore`.
- **Risk / complexity:** None / trivial.

### 3. Stop AMI drift from replacing nodes (D5)

- **Problem:** `most_recent` AMIs + `ami` being a replacement-forcing attribute.
- **Proposed solution:** Pin the Talos AMI by a variable (`talos_ami_id`) or a name filter including the exact Talos version (e.g. `talos-v1.12.*`), and add `lifecycle { ignore_changes = [ami] }` on control plane instances so upgrades go through `talosctl upgrade` (which is how Talos is meant to be upgraded — in place, one node at a time).
- **Alternatives:** Only `ignore_changes` (hides the drift entirely); only pinning (still replaces when you bump it).
- **Tradeoffs:** `ignore_changes` means Terraform no longer reflects the running OS version; that becomes Talos's job.
- **Risk:** Low. **Complexity:** Small.

### 4. Pin the fck-nat module (D3)

- **Proposed solution:** `?ref=v1.6.1` (current tag) or a commit SHA.
- **Risk:** Check that the currently deployed state (if any) matches that version's resources. **Complexity:** Trivial.

### 5. Decide the spot policy for control planes (ADR 006)

- **Problem:** One-time spot terminates etcd members.
- **Proposed solution:** On-demand for prod control plane; for dev either accept it or use persistent spot with `instance_interruption_behavior = "stop"` so the EBS volume survives.
- **Tradeoffs:** Cost (~3× for prod CP) vs cluster survival.
- **Risk:** Changing market options forces instance replacement — must be done node by node with etcd member handling, or before prod is in real use. **Complexity:** Small code, medium operationally.

### 6. Stable Kubernetes API endpoint (D6)

- **Problem:** Endpoint is one node's IP.
- **Proposed solution:** Internal NLB (TCP 6443) across CP nodes, set `cluster_endpoint` to its DNS name. Alternatives: Talos built-in VIP (Layer-2; does **not** work in AWS VPCs), or DNS name with multiple A records (Route 53 private zone; clients may cache dead IPs).
- **Tradeoffs:** NLB ≈ $16+/month; changing the endpoint on an existing cluster means re-rendering config and cert SANs on all nodes.
- **Risk:** Medium on an existing cluster; low on a fresh one. **Complexity:** Medium.

### 7. Harden first-apply ordering (D8, P3)

- **Proposed solution:** Retry loop around the Tailscale install; `depends_on = [module.fck-nat]` on the router; `validation { condition = length(var.tailscale_auth_key) > 0 }` in prod (or remove the `""` default).
- **Risk / complexity:** Low / small.

### 8. Remote state with locking and encryption

- **Problem:** State = only copy of cluster PKI + secrets, on one laptop.
- **Proposed solution:** S3 backend with versioning, SSE-KMS, `use_lockfile = true` (native S3 locking; no DynamoDB needed on recent Terraform), bucket created by a small separate bootstrap config.
- **Alternatives:** HCP Terraform; encrypted local state + backups.
- **Tradeoffs:** Adds a chicken-and-egg bootstrap stack and an AWS dependency for every plan.
- **Risk:** Migration (`init -migrate-state`) must be done carefully with a backup. **Complexity:** Medium.

### 9. Clean up SG rules (D9, P1)

- Remove rules subsumed by `cp_to_cp` and the obsolete 10251/10252 ports; verify then remove or document the `100.64.0.0/10` rules.
- **Risk:** Low in dev; verify on prod with plan. **Complexity:** Small.

### 10. Minimal CI

- GitHub Actions: `terraform fmt -check`, `init -backend=false`, `validate` for both envs, plus tflint. No credentials needed.
- **Tradeoffs:** Another thing to maintain; catches drift between env copies early. **Complexity:** Small.

### Later / only if needed

- Shared stack module to remove dev/prod duplication (ADR 004) — worth it once a third env or workers arrive.
- Separate IAM roles for router vs nodes — needed before granting nodes CCM/CSI permissions.
- Move the Tailscale auth key out of user data (SSM Parameter Store SecureString read at boot, or Tailscale OAuth client with ephemeral keys).
- etcd backups to S3 (Talos `etcd snapshot` via CronJob or scheduled `talosctl`).
- Rename `enviroments` → `environments` — cosmetic; requires moving state files and `credentials/` in lockstep.
