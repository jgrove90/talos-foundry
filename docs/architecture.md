# Architecture

Current state as of 2026-12-13 (ADR 010 implemented). dev is deployed (non-HA); prod is not. The target is production-grade. This describes what the code does.

## System overview

Each environment (`enviroments/dev`, `enviroments/prod`) is a thin root module that calls `modules/cluster` once. One `apply` builds a private AWS VPC, Talos control plane nodes and Tailscale subnet routers. Terraform then reaches the nodes through Tailscale, pushes Talos machine config (with Cilium and the AWS cloud-controller-manager as inline manifests), bootstraps etcd and writes `talosconfig`/`kubeconfig` locally. State lives in an S3-compatible bucket (RustFS) on the owner's TrueNAS.

```mermaid
flowchart LR
  subgraph Workstation
    TF[make apply]
    TS1[tailscale client]
  end
  NAS[(TrueNAS RustFS<br/>terraform state)]
  TSAPI[(Tailscale API)]
  subgraph AWS us-west-2 VPC
    subgraph "AZ a (always)"
      NAT0[fck-nat 0]
      TR0[router 0]
      CP0[Talos CP 0]
    end
    subgraph "AZ b, c (HA only)"
      NAT1[fck-nat 1, 2]
      TR1[router 1]
      CP1[Talos CP 1, 2]
    end
    R53[(private zone<br/>api.cluster.internal)]
  end
  TF -- state --> NAS
  TF -- keys, route approval, split DNS --> TSAPI
  TF -- Talos API :50000 --> TS1
  TS1 <-- WireGuard --> TR0 & TR1
  TR0 & TR1 -- SNAT --> CP0 & CP1
  CP0 -- egress --> NAT0
  CP1 -- egress --> NAT1
```

## The HA switch

`high_availability` (bool) is the only design choice. Everything it controls is in `modules/cluster/locals.tf`:

| | `false` (dev default) | `true` (prod default) |
|---|---|---|
| AZs (first N available, sorted) | 1 | 3 |
| Control plane nodes (one per AZ) | 1 | 3 |
| fck-nat instances (one per AZ, own route table) | 1 | 3 |
| Tailscale routers (subnet 0, 1) | 1 | 2 |
| Cilium operator replicas | 1 | 2 |

Control plane instance type is `t3.medium`, routers `t3.micro`, NAT `t4g.micro` (fck-nat default).

## Components

| Component | Code | Responsibility |
|---|---|---|
| Environment roots | `enviroments/{dev,prod}/` | S3 backend (per-env key), provider pins and config (`default_tags`, explicit AWS profile), one `module "cluster"`, outputs. Identical except `cluster_name`/`high_availability` defaults and the state key. |
| Composition | `modules/cluster` | HA locals, AMI lookups, wiring. |
| Network | `modules/network` | VPC (DNS on), public `/24` at `cidrsubnet(vpc,8,i)`, private `/24` at `cidrsubnet(vpc,8,i+10)`, IGW, public route table, a private route table per AZ, fck-nat (`?ref=v1.6.1`, self-healing ASG of 1) per AZ. `private_subnet_ids` is only output after the NAT instances exist. |
| Security | `modules/security` | Three SGs (control plane, worker, router), strict rules only (below). |
| Compute | `modules/compute` | Talos control plane instances: pinned Sidero AMI, IMDSv2, no user data (they boot into maintenance mode), the control plane instance profile (`modules/cluster/iam.tf`, CCM policy), `ami` ignored after creation. |
| Private DNS | `modules/private-dns` | Zone `<cluster>.internal`, A record `api` → all control plane IPs, TTL 60 (ADR 008). |
| Tailscale router | `modules/tailscale-router` | Per router: single-use pre-authorized tagged key (`tailscale_tailnet_key`), AL2023 instance whose user data installs Tailscale from its dnf repo and runs `tailscale up`, a device lookup that waits up to 10 min for it to join, and route approval for the VPC CIDR. Plus split DNS `<cluster>.internal` → VPC base + 2, and an SSM-only IAM role. |
| Cilium | `modules/cilium` | Renders the Cilium chart locally (`helm_template`) and emits a Talos multi-document patch: delete `KubeFlannelCNIConfig`, `KubeProxyConfig.enabled: false`, `KubeInlineManifestConfig` `cilium`. |
| AWS CCM | `modules/aws-ccm` | Renders the cloud-provider-aws chart (image pinned to the Kubernetes minor, enforced by a precondition) and emits two patches: a node patch (`cluster.externalCloudProvider.enabled`, `KubeNodeConfig.registerWithFQDN`) and a control-plane-only `KubeInlineManifestConfig`. Also the IAM policy for the control plane role. |
| Karpenter | `modules/karpenter` | Renders the Karpenter chart (CRDs included) plus an `EC2NodeClass` (Custom AMI family, the Talos AMI, worker config as user data, 20 GiB gp3 encrypted root, IMDSv2 hop 1) and a `NodePool` (amd64, on-demand, c/m/t families, ≥ 2 GiB memory, CPU limit, consolidation) as control-plane inline manifests. Emits the worker patch (`registerWithTaints: karpenter.sh/unregistered:NoExecute`). AWS side: worker role + instance profile (no policies), the controller IAM policy, SQS interruption queue + 5 EventBridge rules. |
| Talos bootstrap | `modules/talos-bootstrap` | Machine secrets (cluster PKI), control plane config with the Cilium, CCM and Karpenter patches and pinned Kubernetes, the worker config (CCM node patch + Karpenter worker patch, no manifests; consumed by Karpenter, never applied by Terraform), config apply (waits for the router's approved routes), etcd bootstrap, follower config apply, kubeconfig, local credential files. |

## Provisioning flow

1. Network, including the NAT instances. Private subnet IDs are released only after NAT exists, so nothing launches without egress.
2. Security groups; private zone; control plane IAM role; Karpenter worker role, interruption queue and rules; Cilium, CCM and Karpenter renders (local, need `helm.cilium.io`, `kubernetes.github.io`, `github.com` and `public.ecr.aws`).
3. Control plane instances and routers (in parallel). Routers' user data: add Tailscale repo, install, enable forwarding, `tailscale up --advertise-routes=<vpc> --advertise-tags=tag:aws-vpc-router` with their single-use key.
4. `data.tailscale_device` waits for each router to appear; `tailscale_device_subnet_routes` approves the VPC route; split DNS is set.
5. `talos-bootstrap` starts only after the routes are approved (`terraform_data.network_ready`):
   1. Config applied to the bootstrap node (`sort(ips)[0]`), then `talos_machine_bootstrap` initialises etcd.
   2. Config applied to the other control plane nodes.
   3. Talos brings up Kubernetes 1.36.8 and creates the Cilium and CCM objects from the inline manifests. No Flannel, no kube-proxy. The node registers as `ip-…​.us-west-2.compute.internal` with the `node.cloudprovider.kubernetes.io/uninitialized` taint; the CCM sets its `providerID` and zone labels and removes the taint, after which CoreDNS schedules.
   4. Kubeconfig retrieved; `talosconfig` (all control plane IPs as endpoints) and `kubeconfig` (DNS endpoint) written to `credentials/`.

## Network access model

- Nothing in the cluster has a public IP; only NAT instances sit in public subnets.
- Tailscale on Linux SNATs subnet-routed traffic, so operator and Terraform traffic arrives with the router's private IP. "From the tailnet" is therefore expressed as "from the router SG".
- In HA mode both routers advertise the VPC CIDR; Tailscale uses one as primary and fails over.
- Workstations resolve `api.<cluster>.internal` through split DNS → VPC resolver over the subnet route. Nodes use KubePrism (`localhost:7445`); so does Cilium.

### Security groups (strict, the only mode)

| SG | Ingress | Egress |
|---|---|---|
| control plane | all from itself; 6443 + 50000 from router; 6443 + 50001 from worker; Cilium (8472/udp VXLAN, 4240 health, 4244 Hubble, ICMP echo) from worker | 443 anywhere; all to VPC CIDR |
| worker (Karpenter nodes; `karpenter.sh/discovery` tag) | all from itself; 10250, 50000 and Cilium ports from control plane | 443 anywhere; all to VPC CIDR |
| router | none | 443 anywhere; all to VPC CIDR; 41641/udp + 3478/udp anywhere (direct WireGuard) |

NTP needs no rule: Talos's AWS platform and AL2023 use Amazon Time Sync (`169.254.169.123`), and SGs don't filter link-local traffic. Port 80 is not open anywhere (unverified against a real deploy).

## Cilium

- Overlay: VXLAN (`routing-mode: tunnel`), pod IPs from Kubernetes node `podCIDR`s (`ipam: kubernetes`) out of Talos's default `10.244.0.0/16`. Services `10.96.0.0/12`.
- `kubeProxyReplacement: true`: Cilium's eBPF datapath does service load balancing. Envoy runs as the `cilium-envoy` DaemonSet for L7 policy, Ingress and Gateway API.
- Hubble certificates come from a CronJob so the render is identical on every plan.
- Inline manifests are create-only: changes reach a running cluster via `talosctl upgrade-k8s`.

## Karpenter (ADR 011)

- Controller on the control plane (control-plane toleration and node selector, `hostNetwork`, `system-cluster-critical`), 1 replica or 2 with HA. It never runs on nodes it manages. Credentials come from the control plane instance profile (managed policy `<cluster>-karpenter-controller`, attached in `modules/cluster/iam.tf`).
- Non-EKS mode: `eksControlPlane: false` and `clusterEndpoint = https://api.<cluster>.internal:6443`, so it makes no EKS API calls.
- A worker's life:
  1. A pod is Pending.
  2. Karpenter creates a NodeClaim and launches an instance into a discovered private subnet with the worker SG.
  3. Talos boots from the worker config in user data and joins through `api.<cluster>.internal`, registering with `karpenter.sh/unregistered` and the CCM's `uninitialized` taint.
  4. The CCM sets `providerID`, and Karpenter matches the node to its NodeClaim and removes its taint.
  5. When the node is empty or underutilized, consolidation drains it and terminates it.
- Interruptions (AWS Health scheduled changes, instance state changes, spot/rebalance/capacity-reservation warnings) reach Karpenter through EventBridge → SQS (`<cluster>`).
- The worker config (join token and CA) sits in the `EC2NodeClass` object and in each worker's EC2 user data.

## AWS cloud-controller-manager (ADR 011)

- DaemonSet on control plane nodes, `hostNetwork` (IMDS hop limit 1 keeps ordinary pods away from the instance profile), `--configure-cloud-routes=false` (Cilium owns pod routing).
- Finds the cluster's AWS resources by the `kubernetes.io/cluster/<cluster_name> = owned` tag (provider `default_tags`) and load balancer subnets by `kubernetes.io/role/elb` (public) / `kubernetes.io/role/internal-elb` (private).
- Gives nodes `spec.providerID` (`aws:///<az>/<instance-id>`, needed by Karpenter) and `topology.kubernetes.io/zone`; implements `Service type=LoadBalancer`. EBS volumes need the EBS CSI driver (not installed).

## State and data

| Data | Where | Notes |
|---|---|---|
| Terraform state | RustFS on TrueNAS, `terraform-state/aws-talos-foundry/<env>/terraform.tfstate`, lockfile-based locking | Holds the Talos PKI, kubeconfig, talosconfig and (spent) Tailscale auth keys in plaintext. Protected by NAS access control; back it up (bucket versioning / ZFS snapshots). |
| Credentials | `enviroments/<env>/credentials/` | Gitignored, mode 0600. |
| etcd | Root EBS volume of each control plane node | No etcd backups configured yet. |
| Inputs | `enviroments/<env>/terraform.tfvars` (just `vpc_cidr_block`), `env.sh`, AWS profile | tfvars and `env.sh` gitignored. |

## External dependencies

| Dependency | Pin |
|---|---|
| `hashicorp/aws` | `~> 6.0` (locked 6.75.0) |
| `siderolabs/talos` | 0.12.0 |
| `tailscale/tailscale` | 0.30.0 |
| `hashicorp/helm` | `~> 3.3` (locked 3.3.0) |
| `hashicorp/local`, `hashicorp/cloudinit` (via fck-nat) | `~> 2.5`; locked |
| fck-nat module | `?ref=v1.6.1` |
| Talos AMI | `talos-<talos_version>-us-west-2-amd64`, default v1.14.8 |
| Kubernetes | 1.36.8 |
| Cilium chart | 1.20.5 (`helm.cilium.io`) |
| AWS CCM | chart 0.0.12 (`kubernetes.github.io/cloud-provider-aws`), image v1.36.2 (`modules/aws-ccm/locals.tf`) |
| Karpenter | chart 1.15.4 (`oci://public.ecr.aws/karpenter`, `modules/karpenter/locals.tf`) |
| AL2023 AMI | most recent at router creation |
| Tailscale package | latest stable at router boot |

## Authentication

- **AWS:** named profile (`var.aws_profile`, from `AWS_PROFILE` via the Makefile). Set explicitly so it wins over the backend's keys in `AWS_ACCESS_KEY_ID`.
- **State backend:** RustFS keys in `env.sh` as `AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY`.
- **Tailscale:** OAuth client (`TAILSCALE_OAUTH_CLIENT_ID`/`SECRET` in `env.sh`), scopes `auth_keys` (tagged), `devices:core:read`, `devices:routes`, `dns`.
- **Talos API:** mTLS client cert in `talosconfig`. Nodes in maintenance mode accept an unauthenticated config apply from anything that can reach 50000, which is only the routers and other control plane nodes.
- **Router shell:** SSM Session Manager (`make router-shell`). No SSH keys anywhere.

## Known constraints

- **API endpoint is DNS, not load-balanced:** no health checks; a dead node stays in the record until the next apply.
- **Terraform needs the Tailscale path** for anything touching Talos resources.
- **`ami` and router `user_data` are ignored after creation;** replace deliberately to pick up changes.
- **Replacing a router leaves a stale tailnet device** with the same hostname; delete it before re-applying.
- **No storage drivers (EBS CSI) or etcd backups** yet.
- **Workers are on-demand amd64 only**; spot and arm64 are NodePool changes for later.
