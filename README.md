# talos-foundry

Terraform for a self-managed Talos Linux Kubernetes control plane on AWS (us-west-2). Nodes are private-only and reachable over Tailscale. Cilium is the CNI and replaces kube-proxy.

## What it deploys

- A VPC with a public and a private subnet per availability zone, and an fck-nat instance per AZ.
- Talos control plane nodes (official Sidero Labs AMI, pinned release).
- Tailscale subnet routers, joined and approved through the Tailscale Terraform provider, with split DNS for the cluster's private zone.
- A Route 53 private zone: `api.<cluster_name>.internal` is the Kubernetes API endpoint.
- Cilium (with Envoy for L7 features), installed by Talos at bootstrap. No Flannel, no kube-proxy.
- `talosconfig` and `kubeconfig` in `enviroments/<env>/credentials/`.

Not yet included: worker nodes (planned: Karpenter), cloud controller manager, storage drivers.

## One choice: high availability

| `high_availability` | AZs | Control plane nodes | NAT instances | Tailscale routers |
|---|---|---|---|---|
| `false` (dev default) | 1 | 1 | 1 | 1 |
| `true` (prod default) | 3 | 3 | 3 | 2 |

Security groups are always strict: no inbound access except from the Tailscale routers and between nodes, and outbound only HTTPS plus traffic inside the VPC. See [ADR 010](docs/decisions/010-simplified-deployment-model.md).

## Layout

```text
Makefile                 everyday commands (make help)
env.sh.example           template for env.sh (gitignored)
enviroments/{dev,prod}/  thin root modules: backend, providers, one module call
modules/
  cluster/               wires everything together; the HA switch lives here
  network/               VPC, subnets, IGW, fck-nat per AZ
  security/              strict security groups
  compute/               Talos control plane instances
  private-dns/           Route 53 private zone + api record
  tailscale-router/      router instances + Tailscale keys, route approval, split DNS
  cilium/                renders the Cilium chart into a Talos config patch
  talos-bootstrap/       Talos PKI, machine config, etcd bootstrap, credentials
docs/                    architecture, development, ADRs
```

## Prerequisites

Tools: Terraform >= 1.11, `make`, `talosctl`, `kubectl`, AWS CLI (for `make router-shell`), Tailscale on your workstation.

### One-time tailnet setup

1. In the tailnet policy file, let admins own the router tag:
   ```json
   "tagOwners": { "tag:aws-vpc-router": ["autogroup:admin"] }
   ```
2. Let your devices reach the VPC. Only needed if you replaced the default allow-all policy; without it the router is invisible to you (`tailscale ping <node ip>`: "no matching peer") and the apply hangs at `talos_machine_configuration_apply`. Use your VPC CIDR:
   ```json
   "grants": [{ "src": ["autogroup:member"], "dst": ["10.20.0.0/16"], "ip": ["*"] }]
   ```
3. Create an OAuth client (admin console → Settings → Trust credentials) with scopes `auth_keys` (tag `tag:aws-vpc-router`), `devices:core:read`, `devices:routes` and `dns`.
4. On Linux workstations, accept routes and DNS: `tailscale set --accept-routes --accept-dns`.

Terraform does the rest: auth keys, route approval and split DNS. It doesn't manage the policy file, because that would overwrite your other tailnet rules.

### Credentials

- **AWS:** a named AWS CLI profile (static keys or SSO). Pick it with `AWS_PROFILE` (default `default`).
- **`env.sh`:** `cp env.sh.example env.sh` and fill in the RustFS state backend keys and the Tailscale OAuth client. Only the Makefile loads it.

Keep real AWS credentials out of `AWS_ACCESS_KEY_ID` in `env.sh`. Those variables belong to the state backend; the AWS provider deliberately uses the profile instead.

## Deploy

```bash
echo 'vpc_cidr_block = "10.20.0.0/16"' > enviroments/dev/terraform.tfvars

make init ENV=dev
make plan ENV=dev        # read it; look for "must be replaced" on control plane instances
make apply ENV=dev
```

Use `ENV=prod` for production. Optional tfvars: `tags`, `high_availability` (to override the environment default), and the version pins (`talos_version`, `kubernetes_version`, `cilium_version`).

The VPC CIDR must not overlap `10.244.0.0/16` (pods), `10.96.0.0/12` (services), or other routes in your tailnet.

## Use the cluster

```bash
make health ENV=dev            # talosctl health
make nodes ENV=dev             # kubectl get nodes
make cilium ENV=dev            # Cilium pods
make karpenter ENV=dev         # Karpenter, NodePools, NodeClaims, nodes
make router-shell ENV=dev      # shell on the Tailscale router (SSM)
make k9s ENV=dev               # k9s on this cluster
make shell ENV=dev             # subshell where kubectl/k9s/talosctl use this cluster; `exit` to leave
eval "$(make -s kubeconfig ENV=dev)"   # same, but in your current shell
```

These only change the environment of that command or subshell, so your default `~/.kube/config` and `~/.talos/config` (for example a home lab) stay as they are.

## Upgrades

All three are rolled out by `talosctl` first; then the matching variable is updated so new nodes launch on the same version.

- **Talos:** `talosctl upgrade --image ghcr.io/siderolabs/installer:<version>` node by node, then set `talos_version`.
- **Kubernetes:** `talosctl upgrade-k8s --to <version>`, then set `kubernetes_version`. Stay on 1.36 until Cilium supports 1.37. A new minor also needs the matching AWS CCM image in `modules/aws-ccm/locals.tf` (the plan fails until it matches) and a Karpenter version that supports it (`modules/karpenter/locals.tf`, see Karpenter's compatibility matrix), pushed with another `talosctl upgrade-k8s`.
- **Workers:** never upgraded in place. A changed Talos version or worker config changes the `EC2NodeClass`; after `talosctl upgrade-k8s` pushes it, Karpenter sees the drift and replaces workers one by one.
- **Cilium:** set `cilium_version`, `make apply`, then `talosctl upgrade-k8s --to <current k8s version>` to push the new manifest. Talos only creates inline manifests at bootstrap, so the apply on its own changes nothing in the cluster.

## Worker nodes (Karpenter)

Workers appear when pods don't fit anywhere and disappear when they're empty. To watch it happen:

```bash
make shell ENV=dev
kubectl create deployment inflate --image=registry.k8s.io/pause:3.10 --replicas=0
kubectl set resources deployment inflate --requests=cpu=500m,memory=512Mi
kubectl scale deployment inflate --replicas=5
kubectl get nodeclaims -w                        # Karpenter launches an instance
kubectl get nodes -w                             # the Talos worker joins in ~1-2 min
kubectl scale deployment inflate --replicas=0    # the empty node is removed after ~1 min
kubectl delete deployment inflate
```

The NodePool is capped at 8 vCPUs (32 with HA) in `modules/cluster/locals.tf`. Workers boot the same Talos AMI as the control plane, with the worker machine config as EC2 user data.

## Troubleshooting

- **Apply hangs at `data.tailscale_device.router`:** the router hasn't joined within 10 minutes. Open a shell on it (`make router-shell`, or the EC2 serial console) and read `/var/log/tailscale-router-bootstrap.log`. Common causes: the OAuth client doesn't own `tag:aws-vpc-router`, or the NAT isn't passing traffic.
- **Apply hangs at `talos_machine_configuration_apply`:** your machine can't reach the node on port 50000. `ip route get <node ip>` must say `dev tailscale0`. If `tailscale ping <node ip>` says "no matching peer", the policy file doesn't grant you the VPC CIDR (setup step 2) or the route isn't approved.
- **NodeClaim never becomes Ready:** `kubectl describe nodeclaim <name>` and `kubectl -n kube-system logs deploy/karpenter`. `AccessDenied` means an IAM gap. A launched instance that never joins: EC2 console → instance → Actions → Monitor → Get system log (Talos prints to the serial console).
- **Replaced a router:** delete the old, offline device from the Tailscale admin console before applying. Otherwise the hostname lookup can find the stale one.
- **`kubectl`: no such host `api.<cluster>.internal`:** Tailscale DNS isn't accepted on this machine (`tailscale set --accept-dns`).
- **Backend errors on init:** check the RustFS keys in `env.sh` and that the NAS is reachable. If uploads fail on checksum headers, add `skip_s3_checksum = true` to `backend.tf`.

More: [architecture](docs/architecture.md), [development](docs/development.md), [decisions](docs/decisions/README.md).
