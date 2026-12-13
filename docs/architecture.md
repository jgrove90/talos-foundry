# Architecture

Current state as of 2026-09-23 (commit `c706de9` plus the small fixes from the baseline assessment). Nothing is deployed yet; the target is production-grade. This describes what the code does, not what it is intended to become.

## System overview

talos-foundry is a set of Terraform root modules (`enviroments/dev`, `enviroments/prod`) that each create one isolated AWS environment containing a Talos Linux Kubernetes control plane. The control plane nodes have no public IPs. Operators and Terraform itself reach them through a Tailscale subnet router running inside the VPC. After the infrastructure exists, Terraform uses the Talos provider to push machine configuration to the nodes, bootstrap etcd, and fetch a kubeconfig.

```mermaid
flowchart LR
  subgraph Operator workstation
    TF[terraform apply]
    TS1[tailscale client]
  end
  subgraph Tailscale control plane / DERP
    TSC[(tailnet)]
  end
  subgraph AWS us-west-2 VPC
    subgraph Public subnet 0
      NAT[fck-nat instance<br/>ASG of 1]
    end
    subgraph Private subnet 0
      TR[Tailscale subnet router<br/>AL2023 t3.micro]
      CP0[Talos CP-0<br/>bootstrap node]
    end
    subgraph Private subnets 1..n
      CP1[Talos CP-1]
      CP2[Talos CP-2]
    end
    IGW[Internet Gateway]
  end
  TF -- AWS API --> AWS[(AWS APIs)]
  TF -- Talos API :50000 / K8s :6443 --> TS1
  TS1 <--> TSC <--> TR
  TR -- SNAT, routes VPC CIDR --> CP0 & CP1 & CP2
  CP0 & CP1 & CP2 & TR -- 0.0.0.0/0 --> NAT --> IGW
```

Dev creates only CP-0 in one AZ. Prod sets `high_availability = true`, which creates subnets in **every** available AZ in the region (4 in us-west-2) and spreads 3 control plane nodes round-robin across them.

## Components

| Component | Code | Responsibility |
|---|---|---|
| Environment roots | `enviroments/{dev,prod}/` | Wire modules together, choose sizing (`locals.tf`), look up AMIs (`data.tf`), declare backend (`backend.tf`), expose outputs. |
| Network | `modules/network` | VPC (DNS enabled), public subnets `cidrsubnet(vpc,8,i)` → `x.y.0.0/24…`, private subnets `cidrsubnet(vpc,8,i+10)` → `x.y.10.0/24…`, one shared public route table with IGW default route, one private route table per AZ (no default route — fck-nat adds it). |
| NAT | external `RaJiska/terraform-aws-fck-nat` (`?ref=v1.6.1`) | Single NAT instance (t4g.micro, `ha_mode = true` → self-healing ASG of 1) in `public_subnets[0]`; injects `0.0.0.0/0` into every private route table. |
| Security | `modules/security` | Three SGs (control plane, worker, tailscale router) with explicit rule resources; one IAM role + instance profile (`AmazonSSMManagedInstanceCore` + optional extras) shared by all instances. Worker SG exists but nothing uses it. |
| Compute | `modules/compute` | `control_plane_count` on-demand Talos EC2 instances from the Sidero Labs AMI for the pinned `talos_version`, IMDSv2 required, optional static IPs, `ami` changes ignored (upgrade in place). Module still supports one-time spot, but it's turned off in both environments. No user data is passed, so nodes boot into Talos maintenance mode and wait for config. |
| Tailscale router | `modules/vpn-tailscale` | AL2023 instance in `private_subnets[0]`, `source_dest_check = false`, user data installs Tailscale, enables IP forwarding, and runs `tailscale up --advertise-routes=<CIDR> --advertise-tags=tag:aws-vpc-router`. Optional managed EC2 key pair. |
| Private DNS | `modules/private-dns` | Route 53 private hosted zone `<cluster_name>.internal` associated with the VPC; A record `api.<zone>` (TTL 60) listing every control plane private IP. This name is the Kubernetes cluster endpoint (ADR 008). |
| Talos bootstrap | `modules/talos-bootstrap` | Generates cluster PKI (`talos_machine_secrets`), renders control plane config, applies it to the bootstrap node, runs `talos_machine_bootstrap`, applies to followers, retrieves kubeconfig, writes `talosconfig` and `kubeconfig` (mode 0600) to `enviroments/<env>/credentials/`. |

## Provisioning and bootstrap flow

Terraform's dependency graph produces roughly this order in one `apply`:

1. VPC, subnets, route tables, IGW (network).
2. SGs + IAM (security); fck-nat (in parallel with security — neither depends on the other).
3. Control plane instances and Tailscale router (both depend only on network + security + AMI lookups; **neither depends on fck-nat**).
4. Router user data runs on first boot: needs outbound internet (via fck-nat) to install Tailscale and join the tailnet. The advertised route may require approval in the Tailscale admin console unless an ACL `autoApprovers` rule covers `tag:aws-vpc-router`.
5. `talos-bootstrap` (`depends_on` the CP and router modules — i.e. waits for EC2 creation, not for Tailscale readiness):
   1. `talos_machine_secrets` — CA keys, etcd keys, bootstrap tokens. Stored **only in Terraform state**.
   2. The `api.<zone>` record is created from the control plane IPs. Machine config is rendered with `cluster_endpoint = https://api.<cluster_name>.internal:6443`; Talos adds that hostname to the API server certificate automatically. The bootstrap node, used only for the one-time etcd bootstrap and kubeconfig retrieval, is `sort(control_plane_private_ips)[0]` (lexical string sort).
   3. Config applied to the bootstrap node over the Talos API (port 50000) from the operator machine via Tailscale → router → node.
   4. `talos_machine_bootstrap` initialises etcd on that node.
   5. Config applied to remaining nodes; they join etcd.
   6. Kubeconfig retrieved from the bootstrap node; its server is the DNS endpoint. `talosconfig` lists all control plane IPs as endpoints. Both are written to disk.

## Network access model

- Nothing in the cluster has a public IP. Only the fck-nat instance sits in a public subnet.
- The Tailscale router advertises `tailscale_advertise_routes` (intended to equal the VPC CIDR; not derived from it automatically).
- Tailscale on Linux SNATs subnet-routed traffic by default, so traffic from operator devices arrives at nodes with the **router's private IP** as source. The SG rules that actually admit operator traffic are therefore the SG-to-SG rules `tailscale_router_to_kube_api` (6443) and `tailscale_router_to_talos_api` (50000) — plus, in dev, `talos_api` from `0.0.0.0/0` on 50000–50001. The rules keyed on `100.64.0.0/10` (`talos_api_admin`, `tailscale_to_control_plane`, `tailscale_to_worker`) appear not to match anything in the current setup (see assessment; not yet verified against flow logs).
- **API endpoint resolution.** Nodes resolve `api.<zone>` through the VPC resolver. Once running, nodes reach the API through KubePrism (`localhost:7445`, on by default), which balances across the control planes it discovers, so DNS is only their starting point. Operator workstations resolve the zone through Tailscale split DNS pointed at the VPC resolver (VPC base + 2). The router rewrites the query's source address, so the resolver sees it as coming from inside the VPC. This is manual tailnet configuration; see the README.
- Control plane ↔ control plane: all traffic allowed (plus redundant narrower rules for etcd, 10251/10252, 50000).
- Egress: dev allows all. Prod (`enable_strict_egress = true`) allows TCP 80/443 to anywhere and all traffic to the VPC CIDR. DNS (VPC resolver), IMDS and Amazon Time Sync are link-local/AWS-internal and not filtered by SGs.

## State and data

There is no application database. The important persistent data is:

| Data | Where it lives | Notes |
|---|---|---|
| Terraform state | `enviroments/<env>/terraform.tfstate` (local backend, both envs) | Contains Talos machine secrets (cluster CA private keys), kubeconfig, talosconfig and the rendered router user data including the Tailscale auth key, in plaintext. Gitignored. Single copy on the operator's machine. |
| Cluster credentials | `enviroments/<env>/credentials/{talosconfig,kubeconfig}` | Written by `local_sensitive_file`. Gitignored (`credentials/`). |
| etcd | Root EBS volume of each control plane instance | Default root volume; no snapshots, no etcd backup configured. |
| Inputs | `enviroments/<env>/terraform.tfvars` + `TF_VAR_tailscale_auth_key` | Gitignored; required variables: `vpc_cidr_block`, `common_tags` (both envs), `tailscale_auth_key` (required in dev, defaults to `""` in prod). |

## External dependencies

| Dependency | Used for | Version control |
|---|---|---|
| AWS provider `hashicorp/aws` | everything in AWS | `~> 6.0`, locked at 6.66.0 |
| Talos provider `siderolabs/talos` | secrets, config, bootstrap | exactly 0.12.0 |
| `hashicorp/local`, `hashicorp/cloudinit` | credential files; pulled in by fck-nat | `~> 2.5` locked at 2.9.1; cloudinit locked at 2.4.1 |
| fck-nat module (GitHub) | NAT instance | `?ref=v1.6.1` |
| Sidero Labs AMIs (account 540036508848) | Talos OS | exact name `talos-<talos_version>-<region>-amd64` (default v1.14.1) |
| Amazon Linux 2023 AMI | router OS | `most_recent`, but `ami` changes ignored on the instance |
| Tailscale (install.sh, coordination, DERP) | operator + Terraform connectivity | Latest at boot |

Each environment has a `providers.tf` (versions + `region = "us-west-2"`) and a `.terraform.lock.hcl` with hashes for linux_amd64, darwin_arm64 and darwin_amd64.

## Authentication and authorization

- **AWS**: whatever credentials/profile the operator's shell has; region fixed to `us-west-2` in each environment's `providers.tf`.
- **Talos API**: mutual TLS using the client certificate in `talosconfig`, derived from `talos_machine_secrets`. Before first config apply, nodes are in maintenance mode and accept an unauthenticated config apply from anyone who can reach port 50000.
- **Kubernetes API**: admin kubeconfig retrieved at bootstrap. No OIDC/RBAC setup.
- **Tailscale**: pre-authorized auth key passed via user data; device tag `tag:aws-vpc-router` must be permitted by the tailnet ACL for that key.
- **Instance IAM**: one role for all instances with SSM core permissions. Talos has no SSM agent, so the permission is only useful on the router.

## Dev vs prod

| | dev | prod |
|---|---|---|
| AZs / subnets | 1 | all AZs in region (4 in us-west-2) |
| Control plane nodes | 1 × t3.medium | 3 × t3.medium |
| Spot | no | no |
| Egress | open | strict (80/443 + VPC) |
| `talos_api_allowed_cidrs` default | `0.0.0.0/0` | `[]` (must be set in tfvars) |
| SSH to router SG rule | on | off |
| `tailscale_auth_key` | required | defaults to `""` |
| Backend | local | local (S3 block commented out) |
| NAT | single fck-nat in AZ 0 | same |

## Known architectural constraints

- **API endpoint is DNS, not load-balanced**: `api.<zone>` lists every control plane IP but has no health checks. A dead node stays in the record until the next `apply`. Go clients try the next address and nodes use KubePrism. An NLB can be added behind the same name later without certificate changes.
- **Terraform must reach private IPs** during apply, so the Tailscale router is on the critical path of every apply that touches Talos resources.
- **Talos version is pinned** (`talos_version`) and `ami` changes are ignored on instances. Nodes launched later (replacements) use whatever AMI `talos_version` points at then, so keep it equal to the version the cluster runs after `talosctl upgrade`.
- **Single NAT in one AZ**: an AZ-0 outage removes internet egress for every AZ.
- **State is local** and holds the only copy of the cluster PKI.
- **No worker nodes, CNI customisation, CCM or storage drivers** — the cluster runs Talos defaults (Flannel, no AWS integration).
