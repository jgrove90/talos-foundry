# ADR 010: Simplified deployment model

## Status

Accepted (2026-12-13). Implemented the same day; validated (`make validate`, `talosctl validate`). **dev deployed by the owner 2026-12-13** (non-HA); prod not deployed.

Amends ADR 002 (Tailscale router: now provider-managed), ADR 004 (env roots become thin wrappers) and ADR 009 (accepted; versions updated; patch format changed for Talos 1.14, see "Findings during implementation").

## Context

The owner asked for simpler code and fewer choices (2026-12-13), then added a Makefile and a remote state backend:

1. Strict security groups always. No `enable_strict_egress` toggle.
2. Flannel replaced by Cilium, kube-proxy replaced as well. The owner suggested Envoy for kube-proxy.
3. One choice for operators: high availability or not.
4. The Tailscale Terraform provider instead of the hand-written router setup. Open question from the owner: Talos Image Factory or a Terraform provider.
5. A Makefile for everyday commands.
6. State in an S3-compatible bucket (RustFS) on the owner's TrueNAS, backend block supplied by the owner.

Nothing is deployed. No state files exist (checked 2026-12-13), so resource addresses can change freely with no `moved` blocks or state surgery.

### Audit findings (code as of 2026-12-13, uncommitted branch `feat/dns-endpoint-and-baseline-fixes`)

Verified by reading every `.tf` file.

**Options that add branches but no value**

| Item | Where | Problem |
|---|---|---|
| `enable_strict_egress` | security, both envs | Two parallel rule sets (9 egress rules, `count`-switched). Dev defaults to open. |
| `talos_api_allowed_cidrs` | security, both envs | Dev default `0.0.0.0/0` on 50000–50001. Prod default `[]`, which the README says must be set. Operator traffic is SNATed by the router and already matched by the router-SG rules, so this rule is never needed. |
| `tailscale_allowed_cidrs` (`100.64.0.0/10`) rules: `talos_api_admin`, `tailscale_to_control_plane`, `tailscale_to_worker`, `ssh_to_tailscale_router` | security | Never match: the router SNATs subnet traffic (ADR 002). Dead rules. |
| `etcd_client`, `kube_scheduler`, `kube_controller_manager`, `talos_api_internal` | security | Subsets of `cp_to_cp` (all protocols). 10251/10252 are also obsolete ports. Redundant. |
| `use_spot` + `instance_market_options` | compute, both envs | ADR 006 superseded; always false. |
| `key_name`/`compute_key_name` on CP nodes | compute | Talos has no SSH. Does nothing. |
| `associate_public_ip_address`, `user_data`, `security_group_ids` + `security_group_id` | compute, vpn-tailscale | Always false/empty/single. |
| Router SSH key pair (`manage_key_pair`, `key_name`, `public_key_path`, `enable_ssh_from_tailscale`) | vpn-tailscale, security | Router already has `AmazonSSMManagedInstanceCore`; Session Manager gives shell access with no key and no inbound port. |
| `control_plane_private_ips`, `tailscale_router_private_ip` | both envs | Static IPs were useful before the DNS endpoint (ADR 008). Now nothing depends on fixed addresses. |
| `tailscale_advertise_routes`, `tailscale_router_hostname` | both envs | Must equal `vpc_cidr_block` / derive from `cluster_name`; free text invites drift. |
| `additional_iam_policies`, `create_internet_gateway`, `apply_mode`, `environment` | various | Unused or always default. |
| Tag merging in compute, vpn-tailscale (`Project`, `ManagedBy`, …) | modules | AWS provider `default_tags` does this once for every resource. |

**Structure**

- Dev and prod `main.tf`/`variables.tf` are copies that already drift (module order, variable order, `tailscale_auth_key` required in dev, optional in prod). With HA as a variable, the only real difference between the two is defaults.
- HA in `modules/network` uses **every** AZ in the region (4 in us-west-2). The intent is 3 control planes in 3 AZs, so 4 AZs is extra subnets for no benefit.
- HA still has single points of failure in AZ 0: one fck-nat and one Tailscale router.
- One IAM role is shared by the router and the control planes. Talos nodes cannot use SSM, so the control planes carry permissions they never use, and future node permissions (CCM, Karpenter) would leak to the router.

**Tailscale**

- Auth key is a long-lived, reusable key passed by hand (`TF_VAR_tailscale_auth_key`), stored in user data and state.
- Route approval, tag ownership and split DNS are manual steps in the admin console.
- `talos-bootstrap` waits for the router *instance*, not for the route to be live (assessment D8). First apply can fail and need a re-run.
- User data supports dnf, yum and apt, though the AMI is always AL2023.

**Docs**

- README links point at `/home/jgrove/git/...`, which doesn't exist.
- README lists 7 Tailscale variables to set; most go away under this ADR.

## Decision

### 1. Strict security groups only

Delete the toggle and every dead or redundant rule. Final rule set:

| SG | Ingress | Egress |
|---|---|---|
| control plane | all from control plane SG; 6443 from router + worker SG; 50000 from router SG; 50001 from worker SG; Cilium (8472/udp, 4240/tcp, 4244/tcp, ICMP echo) from worker SG | 443/tcp to `0.0.0.0/0`; all to VPC CIDR |
| worker (unused until Karpenter) | all from worker SG; 10250 + Cilium ports from control plane SG | same as control plane |
| router | none | same, plus 41641/udp and 3478/udp to `0.0.0.0/0` for direct WireGuard connections (otherwise traffic is DERP-relayed) |

- Port 80 egress is dropped. Talos image pulls, the discovery service, Tailscale package repos and AL2023 repos are all HTTPS. If something needs 80, it shows up on first deploy, and adding it back is one rule.
- NTP needs no rule. Talos's AWS platform code sets the time servers to Amazon Time Sync, `169.254.169.123` (verified in `platform/aws/aws.go`, v1.14.8). Link-local traffic is not filtered by SGs.
- DNS goes to the VPC resolver, inside the VPC CIDR.

### 2. Cilium replaces Flannel *and* kube-proxy (ADR 009, accepted)

Correction to the request: kube-proxy is replaced by **Cilium itself** (`kubeProxyReplacement=true`, eBPF service load balancing), not by Envoy. Envoy is part of Cilium: since Cilium 1.16 it runs as the `cilium-envoy` DaemonSet and handles only L7 work (HTTP-aware network policy, Ingress, Gateway API). We keep the chart default (Envoy on), so the L7 features are there when needed. One install covers CNI, service load balancing and the L7 proxy.

Implementation as in ADR 009 (chart rendered by `helm_template`, installed as a Talos inline manifest), except for the patch format (Talos 1.14 multi-document; see "Findings during implementation"). Versions re-checked on 2026-12-13:

| Pin | ADR 009 (2026-09-25) | Now |
|---|---|---|
| Talos | v1.14.1 | **v1.14.8** (latest stable, 2026-12-09) |
| Cilium | 1.20.2 | **1.20.5** (latest stable, 2026-11-17; 1.21 still pre-release) |
| Kubernetes | 1.36.5 | **1.36.8** (latest 1.36 patch, 2026-12-09) |
| Talos provider | 0.12.0 | 0.12.0 (still latest stable; 0.13 is beta) |

Talos v1.14.8 defaults to Kubernetes 1.37.1, and Cilium 1.20.5 still lists only 1.33–1.36 as supported (`requirements.rst` at v1.20.5). The Kubernetes pin is still needed.

### 3. One HA switch

One variable, `high_availability` (bool): dev defaults to `false`, prod to `true`. Everything else derives from it in one `locals` block:

| | `false` | `true` |
|---|---|---|
| AZs / private + public subnets | 1 | 3 (first three available AZs, not all) |
| Control plane nodes | 1 | 3, one per AZ |
| fck-nat instances | 1 | 1 per AZ, each owning its AZ's private route table |
| Tailscale routers | 1 | 2 in different AZs, same advertised route (Tailscale fails over between them) |
| Cilium operator replicas | 1 | 2 |

Instance sizes stay as locals inside the module, not variables.

### 4. Tailscale: Terraform provider, router stays an EC2 instance. No Image Factory.

**Not using Image Factory / Tailscale on Talos nodes.** Reasons:

- Chicken-and-egg: Talos nodes boot into maintenance mode and get Tailscale credentials only from the machine config, which Terraform must deliver over a network path that already exists. A router is needed for bootstrap regardless.
- Image Factory produces disk images, not AMIs. Using a custom schematic on AWS means importing an AMI (S3 + snapshot import) per release, or booting the stock AMI and immediately running `talosctl upgrade` to the factory installer. Both add a pipeline to maintain.
- The CNI change (item 2) is machine config, not an image change, so Image Factory isn't needed for that either.
- Revisit if the cluster needs system extensions later (for example GPU drivers on Karpenter workers): `talos_image_factory_schematic` (already in the Talos provider) plus `machine.install.image`.

**Using `tailscale/tailscale` provider (v0.30.0, pin exactly; pre-1.0)** for everything that was manual:

| Resource | Replaces |
|---|---|
| `tailscale_tailnet_key` per router: single-use, pre-authorized, not ephemeral, `tags = ["tag:aws-vpc-router"]`, 1 h expiry, `recreate_if_invalid = "never"` | Long-lived reusable key in `TF_VAR_tailscale_auth_key`. After first use the key is spent, so what sits in state and user data is worthless. |
| `data "tailscale_device"` (by hostname, `wait_for`) + `tailscale_device_subnet_routes` | Manual route approval, **and** the readiness gate: `talos-bootstrap` depends on the route resource, so it starts only once the router is online and approved (fixes assessment D8). |
| `tailscale_dns_split_nameservers` (`<cluster>.internal` → VPC base + 2) | Manual split DNS step and the `tailscale_split_dns` output. Manages only that domain; other tailnet DNS settings are untouched. |

The router's user data shrinks to: add the Tailscale dnf repo, install, enable forwarding, `tailscale up --authkey … --advertise-routes=<vpc_cidr> --advertise-tags=tag:aws-vpc-router --hostname=<cluster>-router-<n>`. No curl-to-shell, no package-manager detection. A user-data change does not replace the instance (it is updated in place on stop/start), and key recreation is disabled, so the key does not churn.

**Not managed by Terraform:** the tailnet policy file. `tailscale_acl` owns the *whole* policy, which would overwrite the owner's other tailnet rules. One-time manual setup per tailnet stays:

1. `tagOwners`: `"tag:aws-vpc-router": ["autogroup:admin"]`.
2. Create an OAuth client with scopes `auth_keys` (tag `tag:aws-vpc-router`), `devices:core:read`, `devices:routes`, `dns`. Export `TAILSCALE_OAUTH_CLIENT_ID` / `TAILSCALE_OAUTH_CLIENT_SECRET` before `terraform apply`. No Tailscale secret goes in tfvars.

### 5. Structure and cleanup

- **New `modules/cluster`** composes network, NAT, security, compute, private DNS, Tailscale, Cilium and bootstrap. Each `enviroments/<env>/` keeps `backend.tf`, `providers.tf`, lock file, a ~10-line `main.tf` calling `modules/cluster`, a short `variables.tf` and `outputs.tf`. Separate directories, and so separate state, stay (ADR 004's reason); the duplicated wiring goes.
- **Env-level variables after the change:** `cluster_name`, `vpc_cidr_block`, `high_availability`, `talos_version`, `kubernetes_version`, `cilium_version`, `tags`. A minimal tfvars is just `vpc_cidr_block`.
- **Provider `default_tags`** replaces per-module tag merging.
- **IAM split:** the router gets its own role (SSM only). Control planes get no instance profile until something needs one (CCM, Karpenter).
- **Remove** every variable listed in the audit, the router key-pair resource, the SSH rule, `control_plane_public_ips` / `iam_instance_profile_name` outputs, `tailscale_split_dns` output.
- **Rename** `modules/vpn-tailscale` → `modules/tailscale-router` (holds the EC2 instances and the Tailscale resources).
- **New providers:** `tailscale/tailscale` 0.30.0 and `hashicorp/helm ~> 3.3` (from ADR 009). Lock files regenerated for linux_amd64, darwin_arm64, darwin_amd64.
- **Docs:** rewrite README around the new four-step flow (tailnet one-time setup → export AWS + Tailscale OAuth creds → tfvars with `vpc_cidr_block` → apply). Fix the broken absolute links. Update `architecture.md`, `development.md`, CLAUDE.md (manual steps section), baseline assessment status.

### 6. Remote state on TrueNAS (RustFS)

Both environments use the owner's S3 backend block (`bucket = "terraform-state"`, RustFS endpoint, path-style, `use_lockfile`, AWS-only checks skipped), with **one change: the key is per environment** (`aws-talos-foundry/dev/terraform.tfstate`, `aws-talos-foundry/prod/terraform.tfstate`). With the single key from the original block, dev and prod would have read and overwritten the same state.

**Two sets of AWS-style credentials, kept apart.** The S3 backend reads `AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY`. Those come from `env.sh` and belong to RustFS. The AWS provider would read the same variables and call AWS with the NAS keys. Fix: the provider sets `profile = var.aws_profile` explicitly. In the AWS SDK for Go v2 (`config/resolve_credentials.go`), a profile set in configuration wins over environment keys, but `AWS_PROFILE` in the environment does **not**. The Makefile passes `TF_VAR_aws_profile=$(AWS_PROFILE)` and removes `AWS_PROFILE`, `AWS_DEFAULT_PROFILE` and `AWS_SESSION_TOKEN` from Terraform's environment, so the backend always gets exactly the RustFS keys. Real AWS credentials must therefore live in a named profile (static or SSO).

`required_version = ">= 1.11"` for `use_lockfile`.

### 7. Makefile

At the repo root. `ENV=dev|prod` (default dev), `AWS_PROFILE` (default `default`). `env.sh` is sourced into each recipe's shell only.

| Target | Does |
|---|---|
| `fmt`, `fmt-check`, `validate`, `lock` | Code checks. `validate`/`lock` work on a scratch copy with `-backend=false`, so they need no credentials and never create `.terraform/` in env dirs. Safe for agents. |
| `check`, `init`, `plan`, `apply`, `output`, `destroy` | Owner only. `plan` saves `tfplan`; `apply` applies only a saved plan; `destroy` asks you to type the env name. |
| `health`, `dashboard`, `nodes`, `cilium`, `router-shell`, `kubeconfig` | Day-2 helpers: talosctl/kubectl with this env's credentials, SSM shell on the router. |

`env.sh.example` lists the four variables `env.sh` must set.

### Findings during implementation (2026-12-13)

- **Talos 1.14 multi-document config (changes ADR 009).** With the v1.14 contract, Talos generates networking as separate documents (`KubeNetworkConfig`, `KubeProxyConfig`, `KubeFlannelCNIConfig`), and rejects the legacy v1alpha1 fields next to them. Verified: applying ADR 009's patch (`cluster.network.cni.name: none`, `cluster.proxy.disabled: true`) with `talosctl machineconfig patch` v1.14.8 fails with three conflict errors. The patch now (source: `pkg/machinery/config/types/k8s/{flannel,proxy,inline_manifest}.go` at v1.14.8):
  - deletes `KubeFlannelCNIConfig` (`$patch: delete`), which is how Talos disables Flannel;
  - sets `KubeProxyConfig.enabled: false`;
  - adds a `KubeInlineManifestConfig` document (`name: cilium`, `manifest: <chart>`), replacing `cluster.inlineManifests`.

  The generated control plane config passes `talosctl validate --mode cloud --strict` (v1.14.8). Rendered values checked: `kube-proxy-replacement: true`, `ipam: kubernetes`, VXLAN tunnel, agent uses `localhost:7445`, `cilium-envoy` DaemonSet present, Hubble certs via CronJob. A second render is identical (`plan -detailed-exitcode` = 0). Manifest size about 62 KB.
- `tailscale_device.wait_for` must be a literal: the provider validates it before variables are known.
- `make lock` resolved fresh versions: AWS provider 6.66.0 → 6.75.0 (nothing deployed, so no state concern).
- Verified by the first dev deploy (2026-12-13): the OAuth scopes as listed; the RustFS backend with `use_lockfile`; the router install and `tailscale up` flow without port 80 egress; route approval; split DNS; bootstrap with Cilium (no kube-proxy, no Flannel). Still not verified: the stale-device lookup behaviour; HA mode.
- First-deploy findings:
  - A tailnet policy that is not allow-all must grant the owner's devices the VPC CIDR. Without it the router is invisible to the client and the apply hangs at `talos_machine_configuration_apply` until timeout. Added to the README setup steps.
  - `hubble-generate-certs` stays Pending on a control-plane-only cluster (no toleration); harmless, resolves when workers exist (ADR 011).
  - `make apply` now deletes the saved plan when the apply fails (it is stale either way); `make router-shell` checks for the SSM plugin.

## Alternatives Considered

| Option | Why not |
|---|---|
| Keep `enable_strict_egress` with strict as default | Still two code paths to test; owner asked for no option. |
| Single root module with `-var-file` per env | Fewer directories, but nothing stops `terraform apply -var-file=prod.tfvars` against dev's state. Separate dirs make the wrong state hard to pick. |
| Tailscale extension on Talos nodes (Image Factory) | Doesn't remove the router (bootstrap needs it); needs an AMI import pipeline or an upgrade on first boot. See item 4. |
| Manage the tailnet ACL with `tailscale_acl` | Overwrites the entire policy file, including rules unrelated to this cluster. |
| `autoApprovers` in the ACL instead of `tailscale_device_subnet_routes` | No Terraform readiness gate, so the bootstrap race stays. And still a manual ACL edit. |
| Tailscale SSH on the router instead of SSM | Needs `ssh` rules in the tailnet ACL. SSM already works through the existing role. |
| Keep a single NAT/router in HA mode | Losing AZ 0 would remove egress and admin access for the whole cluster, which defeats HA. Extra cost: about 2 × fck-nat (t4g.nano) + 1 router (t3.micro). |
| Envoy as kube-proxy replacement | Not a thing on its own: Envoy is an L7 proxy. Cilium's eBPF datapath replaces kube-proxy; Envoy runs inside Cilium for L7 features. |
| Kubernetes 1.37 (Talos default) | Not in Cilium 1.20's supported list. Revisit at Cilium 1.21 GA. |

## Rationale

The deployment ends up with one real choice (HA), no security toggles, and no manual console steps beyond a one-time tailnet setup. Fewer variables means fewer invalid combinations: today, dev can be configured with the Talos API open to `0.0.0.0/0`, and that is no longer possible. Tailscale readiness becomes part of the dependency graph instead of a race.

## Consequences

- Breaking change for anyone with existing tfvars: most variables disappear. No deployed state exists, so no migration is needed.
- Three providers become pre-1.0 pins (talos, tailscale; helm is 3.x). Bumps should be deliberate.
- `terraform plan` needs Tailscale OAuth credentials and internet access (chart download, Tailscale API).
- Replacing a router leaves the old device in the tailnet under the same hostname, and the `tailscale_device` lookup can then match the stale one. Runbook item: delete the old device in the admin console before re-applying. Not verified yet whether the provider errors or picks one.
- HA costs more: 3 AZs of subnets, up to 3 NAT instances, 2 routers.
- Cilium/Kubernetes upgrade procedure from ADR 009 (`talosctl upgrade-k8s`) applies.

## Date

2026-12-13
