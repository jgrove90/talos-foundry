# Development

## Prerequisites

Verified on the owner's workstation 2026-09-23: Terraform 1.15.9, talosctl, kubectl 1.36, tailscale 1.102, aws-cli 2.34.

- Terraform `>= 1.0` (the declared constraint; anything recent works).
- AWS credentials able to manage VPC, EC2, IAM roles/instance profiles, key pairs, ASGs (fck-nat).
- A Tailscale tailnet with:
  - a reusable, pre-authorized auth key allowed to apply `tag:aws-vpc-router` (the tag must exist in `tagOwners`);
  - ideally an `autoApprovers` rule so the router's advertised route is approved automatically.
- Tailscale running on your workstation, accepting routes (`tailscale up --accept-routes` on Linux).
- `talosctl`, `kubectl` for using the cluster afterwards.
- **Tailscale split DNS** for `<cluster_name>.internal` → VPC resolver. It's a manual step, done once per tailnet; see the README section "Manual step: Tailscale split DNS". `terraform output tailscale_split_dns` prints the values.

## Configuration

Each environment reads `enviroments/<env>/terraform.tfvars` (gitignored). Minimal example:

```hcl
vpc_cidr_block             = "10.20.0.0/16"
tailscale_advertise_routes = "10.20.0.0/16"   # keep equal to vpc_cidr_block
common_tags = {
  Owner = "you"
}

# prod only — must be non-empty
talos_api_allowed_cidrs = ["10.20.0.0/16"]

# optional
# control_plane_private_ips        = ["10.20.10.10", "10.20.11.10", "10.20.12.10"]
# tailscale_router_private_ip      = "10.20.10.5"
# manage_tailscale_router_key_pair = true
# tailscale_router_key_name        = "talos-prod-router"
# tailscale_router_public_key_path = "~/.ssh/id_ed25519.pub"
```

Private subnets are `x.y.10.0/24`, `x.y.11.0/24`, … (one per AZ), so static IPs must fall in those ranges and avoid the first 4 addresses and the last one of each subnet.

Pass the Tailscale key through the environment, not tfvars:

```bash
export TF_VAR_tailscale_auth_key="tskey-auth-..."
```

## Upgrading Talos

The AMI is only used when an instance is created. To upgrade a running cluster, use `talosctl upgrade --image ghcr.io/siderolabs/installer:<version>` node by node, then set `talos_version` to the same version so any replacement nodes launch on it. Changing `talos_version` alone does not upgrade running nodes, because `ami` changes are ignored.

## Everyday commands

```bash
# from repo root
terraform fmt -recursive

cd enviroments/dev
terraform init
terraform validate
terraform plan -out=tfplan
terraform apply tfplan
```

Always review the plan for `must be replaced` on `aws_instance.control_plane` — that means etcd data on that node is going away.

### Validating without real credentials or touching env dirs

```bash
tmp=$(mktemp -d)
tar --exclude=.git -cf - . | tar -x -C "$tmp"   # includes uncommitted changes
for e in dev prod; do (cd "$tmp/enviroments/$e" && terraform init -backend=false -input=false >/dev/null && terraform validate); done
```

Both environments validate cleanly as of 2026-09-23. Do not run `terraform init` inside `enviroments/<env>` just to validate. If provider versions change, regenerate the lock file in the scratch copy with `terraform providers lock -platform=linux_amd64 -platform=darwin_arm64 -platform=darwin_amd64` and copy it back. There are no automated tests, no tflint config, no pre-commit hooks and no CI.

## Using the cluster

```bash
cd enviroments/dev
talosctl --talosconfig credentials/talosconfig health
talosctl --talosconfig credentials/talosconfig dashboard
KUBECONFIG=credentials/kubeconfig kubectl get nodes
```

## Debugging

| Symptom | Check |
|---|---|
| `kubectl`: `no such host` for `api.<cluster>.internal` | Split DNS not configured or not accepted: check the Tailscale admin DNS settings, run `tailscale set --accept-dns=true`, then `dig api.<cluster>.internal`. |
| Apply hangs/fails on `talos_machine_configuration_apply` | Is the router in your tailnet (`tailscale status`)? Is its route approved? Is your client accepting routes? `ping` a node's private IP. |
| Router never joins tailnet | Router has no public IP; use SSM Session Manager (`aws ssm start-session --target <id>`) and read `/var/log/tailscale-router-bootstrap.log`. Common causes: NAT not ready when user data ran (the script does not retry the install), expired auth key, tag not permitted by ACL. User data runs only on first boot; fix and replace the instance or rerun the script manually. |
| `terraform plan` wants to replace a control plane node | Something other than `ami` changed (subnet, private IP, market options). Do **not** apply until you understand why: replacing a node destroys its etcd member. |
| `data.aws_ami.talos` finds no image | `talos_version` must be an exact published release (e.g. `v1.14.1`); check with `aws ec2 describe-images --owners 540036508848 --filters Name=name,Values='talos-v1.14.*-us-west-2-amd64'`. |

## Adding or changing things

- Change wiring in **both** `enviroments/dev/main.tf` and `enviroments/prod/main.tf`, then `diff` them.
- New module inputs: add `description`, `type`, sensible default, and `validation` where there is an invariant.
- Update `docs/architecture.md` for structural changes; add an ADR for significant decisions.

## Deployment workflow

Manual, from a single workstation: `plan` → review → `apply` per environment. State stays in the environment directory. There is no remote state, locking, or pipeline, so only one person should ever operate an environment, from one machine, and the state file should be backed up out of band.

## Teardown

`terraform destroy` in the environment directory removes everything including the cluster and its etcd data. Whether refreshing the Talos resources during destroy needs Tailscale connectivity has not been verified; keep the router up until destroy finishes. Not to be run without explicit intent.
