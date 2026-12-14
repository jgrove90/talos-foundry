# ADR 009: Cilium as CNI, installed through Talos inline manifests

## Status

Accepted through ADR 010 (2026-12-13), with two amendments there: pins are now Talos v1.14.8, Cilium 1.20.5, Kubernetes 1.36.8, and the patch uses the Talos 1.14 multi-document format (`KubeFlannelCNIConfig` deleted, `KubeProxyConfig.enabled: false`, `KubeInlineManifestConfig`). The YAML in item 1 below is the original, superseded format: Talos 1.14 rejects it.

## Context

The cluster currently runs Talos's defaults: Flannel as the CNI and kube-proxy. The target is production-grade, and workers will be added by Karpenter. The owner chose Cilium, installed through Talos inline manifests with an overlay network (2026-09-25). GitOps (Argo CD / Flux) is out of scope for now.

Facts checked on 2026-09-25:

- Talos v1.14.1 defaults to Kubernetes **1.37.0** (`pkg/machinery/constants`). The Talos provider 0.12.0 (machinery v1.14.0) renders the same default.
- The latest Cilium stable is **1.20.2**. Its docs list Kubernetes **1.33–1.36** as supported (`requirements.rst`), not 1.37. The latest 1.36 patch is **1.36.5**.
- KubePrism is on by default (`localhost:7445`); ADR 008.
- Talos applies inline manifests **create-only**: existing objects are skipped (`internal/app/machined/pkg/controllers/k8s/manifest_apply.go`). Updates happen through `talosctl upgrade-k8s`, which syncs bootstrap manifests.
- Rendering the Cilium chart with `helm_template` (hashicorp/helm 3.3.0) works offline, with no cluster access, and produces about 64 KB of manifests. The chart's default Hubble TLS mode (`hubble.tls.auto.method=helm`) generates new certificates on every render, so every `plan` would show a machine-config diff. `method=cronJob` renders identically each time (verified by rendering twice and comparing hashes).
- Security groups today allow all traffic control plane↔control plane and worker↔worker. Between control plane and workers they allow only 6443 and 50001 (worker→cp) and 10250 (cp→worker). Cilium's overlay and health checks between those groups would be blocked.

## Decision

1. **New module `modules/cilium`.** A `data "helm_template"` renders the pinned Cilium chart and outputs one Talos config patch:
   ```yaml
   cluster:
     network:
       cni: { name: none }        # disable Flannel
     proxy: { disabled: true }    # Cilium replaces kube-proxy
     inlineManifests:
       - name: cilium
         contents: <rendered chart>
   ```
   The patch is passed to `modules/talos-bootstrap` through its existing, currently unused `controlplane_config_patches` input, so it applies to control plane nodes only.
2. **Cilium settings.** These follow Talos's documented Cilium setup:
   - `ipam.mode=kubernetes`: VXLAN overlay, with pod ranges taken from Talos's `podSubnets` (default `10.244.0.0/16`), so the pod CIDR is defined in one place.
   - `kubeProxyReplacement=true`, with `k8sServiceHost=localhost` and `k8sServicePort=7445` (KubePrism).
   - `cgroup.autoMount.enabled=false`, `cgroup.hostRoot=/sys/fs/cgroup`.
   - A reduced `securityContext.capabilities` set (Talos does not allow `SYS_MODULE`).
   - `hubble.tls.auto.method=cronJob`, so renders are identical.
   - `operator.replicas` from environment locals: dev 1 (a single node; the second replica would stay Pending because of anti-affinity), prod 2.
3. **Pin Kubernetes to 1.36.5** with a new `kubernetes_version` variable per environment. It feeds both `talos_machine_configuration.kubernetes_version` and `helm_template.kube_version`. This keeps us on a version Cilium supports and closes assessment P4 (the default Kubernetes version changing with provider upgrades).
4. **Pin Cilium 1.20.2** with a `cilium_version` variable per environment.
5. **Security group rules, both directions between the control plane and worker SGs:**
   - UDP 8472 (VXLAN)
   - TCP 4240 (health)
   - TCP 4244 (Hubble peer)
   - ICMP echo (health)

   The worker SG is unused today, but Karpenter nodes will use it, so this avoids a silent failure later.
6. **Add the helm provider** (`hashicorp/helm ~> 3.3`) to each environment's `providers.tf` with an empty `provider "helm" {}` block: rendering needs no cluster connection. Regenerate the lock files.
7. **Upgrades:**
   - Bumping `cilium_version` changes the config Terraform pushes, but the cluster only changes when the owner runs `talosctl upgrade-k8s --to <current k8s version>`.
   - Kubernetes upgrades run `talosctl upgrade-k8s --to <new>` first, then `kubernetes_version` is updated to match. This is the same pattern as `talos_version` (ADR 007).

## Alternatives Considered

| Option | Why not |
|---|---|
| `helm_release` from Terraform after bootstrap | Terraform would need to reach the Kubernetes API (and split DNS) on every apply, and the cluster would sit without a CNI between the two steps. |
| Manual `cilium install` | Not reproducible. |
| Vendored `helm template` output committed to git, read with `file()` | No new provider and reviewable YAML, but a ~64 KB file to regenerate by hand. Settings would live in a script instead of HCL. |
| Talos `extraManifests` (URL) | Needs a hosted, pre-rendered manifest, and the rendered values still have to come from somewhere. |
| Cilium job-based install from inline manifests (Talos docs method) | Adds a Job that pulls the Cilium CLI at bootstrap. More moving parts, and the version is hidden in the job spec. |
| AWS ENI IPAM | Pods take VPC IPs from `/24` private subnets (~250 per AZ). Karpenter scaling would exhaust them, and the operator would need IAM for ENI management. |
| Keep Kubernetes 1.37 | Not in Cilium 1.20's supported list; wait for a Cilium release that supports it. |

## Rationale

The cluster comes up with a working CNI in a single `apply`, and Terraform never needs Kubernetes API access. Versions and settings live in HCL, and upgrades follow the same Talos-native rollout pattern already chosen for the OS.

## Consequences

- `terraform plan` downloads the chart from `https://helm.cilium.io`, so plans need internet access.
- Rendered manifests (~64 KB) live in Terraform state and in the Talos machine config. Machine config goes over the Talos API, not EC2 user data, so user-data size limits don't apply.
- Changing Cilium settings or version has no effect on a running cluster until `talosctl upgrade-k8s`. This needs to be in the runbook, or it will look like the change was ignored.
- If GitOps is adopted later, ownership of the Cilium objects has to be handed over deliberately. Argo CD's apply-based sync can adopt them; Flux's Helm controller needs adoption annotations.
- The VPC CIDR must not overlap the pod range (`10.244.0.0/16`) or the service range (`10.96.0.0/12`).
- Not included, possible follow-ups: Hubble Relay/UI, WireGuard node-to-node encryption, Cilium network policies, and the worker config patches Karpenter nodes will need.

## Date

2026-09-25
