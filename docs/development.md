# Development

Everyday commands go through the Makefile at the repo root (`make help`). `ENV=dev|prod` selects the environment (default `dev`).

## Prerequisites

- Terraform >= 1.11 (S3 backend `use_lockfile`). Verified with 1.17.3 on 2026-12-13.
- `make`, `talosctl` (match `talos_version`), `kubectl`, AWS CLI v2 with the Session Manager plugin, Tailscale on the workstation.
- An AWS CLI profile with rights to manage VPC, EC2, ASGs, IAM roles/instance profiles, Route 53 private zones.
- Tailnet one-time setup and `env.sh`: see the README ("Prerequisites").

## Configuration

`enviroments/<env>/terraform.tfvars` (gitignored). Minimum:

```hcl
vpc_cidr_block = "10.20.0.0/16"
```

Optional: `tags`, `high_availability`, `talos_version`, `kubernetes_version`, `cilium_version`, `aws_profile` (normally set by the Makefile from `AWS_PROFILE`; a tfvars value would override it).

## Code workflow

```bash
make fmt         # format
make validate    # fmt-check + init -backend=false + validate, both envs, in a scratch copy
make lock        # regenerate both lock files (linux_amd64, darwin_arm64, darwin_amd64)
```

`validate` and `lock` never touch the backend or the env directories' `.terraform/`, and need no credentials. They do need the Terraform registry and GitHub.

To check the Cilium patch without AWS, a throwaway root module that calls `modules/cilium` plus `talos_machine_secrets` and `data.talos_machine_configuration` renders a full control plane config locally. Then run `talosctl validate --config <file> --mode cloud --strict`. Everything stays local; this is how the multi-document patch was verified (ADR 010).

There are no tests, no tflint config and no CI.

## Deployment workflow (owner)

```bash
make init ENV=dev
make plan ENV=dev
make apply ENV=dev
```

`apply` only applies the saved `tfplan`. Always check the plan for `must be replaced` on `aws_instance.control_plane`: that destroys the etcd member on that node.

State is remote (RustFS, per-environment key) with lockfile-based locking, so a second operator, or a second terminal, is blocked while an apply runs.

## Upgrades

| What | Roll out | Then set |
|---|---|---|
| Talos | `talosctl upgrade --image ghcr.io/siderolabs/installer:<v>` node by node | `talos_version` |
| Kubernetes | `talosctl upgrade-k8s --to <v>` | `kubernetes_version` |
| Cilium | set `cilium_version`, `make apply` | then `talosctl upgrade-k8s --to <current k8s>` to sync manifests |

Check that Cilium supports the target Kubernetes version (`Documentation/network/kubernetes/requirements.rst` in the Cilium release) before moving Kubernetes. As of 2026-12-13, Cilium 1.20 supports up to 1.36.

## Using the cluster

```bash
make health ENV=dev
make nodes ENV=dev
make cilium ENV=dev
make karpenter ENV=dev
make router-shell ENV=dev
make k9s ENV=dev
make shell ENV=dev                     # subshell with KUBECONFIG/TALOSCONFIG set; exit to leave
eval "$(make -s kubeconfig ENV=dev)"   # or set them in the current shell
```

## Debugging

| Symptom | Check |
|---|---|
| Apply waits at `data.tailscale_device.router`, then fails | The router didn't join within 10 min. `make router-shell`, read `/var/log/tailscale-router-bootstrap.log`. Causes: OAuth client doesn't own `tag:aws-vpc-router`; key expired before boot (it lasts 1 h); no egress. User data runs once: fix, then `terraform apply -replace='module.cluster.module.tailscale_router.aws_instance.router[0]'`, after deleting the old device in the Tailscale console. |
| Apply fails on `talos_machine_configuration_apply` | `ip route get <node ip>` must say `dev tailscale0`. Not: `tailscale set --accept-routes`. `tailscale ping <node ip>` says "no matching peer": the tailnet policy doesn't grant your devices the VPC CIDR, or the route isn't approved. |
| `kubectl`: `no such host` | `tailscale set --accept-dns`; `dig api.<cluster>.internal`. |
| Backend `init` fails | `env.sh` keys, NAS reachability, TLS. Checksum errors from RustFS: add `skip_s3_checksum = true` to `backend.tf`. |
| AWS calls fail with invalid credentials | The provider is using the wrong profile. Check `AWS_PROFILE` / `make check`. Real AWS keys must not be in `env.sh`. |
| `data.aws_ami.talos` finds no image | `talos_version` must be an exact published release: `aws ec2 describe-images --owners 540036508848 --filters Name=name,Values='talos-v1.14.*-us-west-2-amd64'`. |
| Plan wants to replace a control plane node | Something other than `ami` changed (subnet, AZ count). Don't apply until you understand why. |

## Changing things

- Wiring lives in `modules/cluster`; env roots should stay identical except defaults and the state key (`diff -r enviroments/dev enviroments/prod`).
- New inputs: `description`, `type`, `validation` where there's an invariant.
- Structural change → update `docs/architecture.md`; significant decision → new ADR.

## Teardown

`make destroy ENV=dev` asks you to type the env name. It removes the cluster, its etcd data and, effectively, its PKI. Keep the routers up until it finishes: Talos resources may need the Tailscale path during refresh (not verified).
