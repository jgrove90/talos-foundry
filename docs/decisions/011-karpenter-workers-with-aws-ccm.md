# ADR 011: Worker nodes from Karpenter, with the AWS cloud-controller-manager

## Status

Accepted (2026-12-13, owner). Phase 1 implemented and deployed on dev 2026-12-13 (rebuild); owner confirmed the checks. Phase 2 implemented and deployed on dev 2026-12-13: workers launch, join, get initialized and are consolidated away when empty (see "First phase 2 deploy"). Implementation is in two phases, each deployed and checked on dev before the next (see "Plan").

## Context

dev was deployed on 2026-12-13 (ADR 010, non-HA): one control plane node, no workers. Pods without a control-plane toleration stay Pending (first seen: Cilium's `hubble-generate-certs` job). The plan since ADR 009 has been "workers provisioned by Karpenter". On 2026-12-13 the owner asked whether Karpenter works with Talos at all, then whether Karpenter should run on the control plane.

### Facts checked (2026-12-13)

**Karpenter on non-EKS clusters**

- AWS documents and supports the Karpenter AWS provider on EKS only. The getting-started guide assumes EKS (IRSA, `aws eks describe-cluster`).
- Users on self-built clusters report startup failures (`not a valid CLUSTER_ENDPOINT URL`), and "missing endpoints and permissions" on kubeadm (kubernetes-sigs/karpenter discussion #2288). In both cases this is EKS wiring that has to be supplied by hand.
- Sidero Labs publishes "Autoscale Your Talos Cluster on AWS with Karpenter" (docs.siderolabs.com, read in full 2026-12-13). It is written for **Omni**:
  - It uses Omni-generated AMIs that carry the Omni join details, so the `EC2NodeClass` has `amiFamily: Custom` and no user data. Omni pushes the machine config after boot.
  - `settings.clusterEndpoint` is the Omni API URL.
  - The controller gets AWS credentials from an instance profile on a control plane node. It runs there with a control-plane toleration and Karpenter 1.8.1.
  - The same instance profile is handed to the workers.
  - The control plane node's zone label is set by hand (`topology.kubernetes.io/zone`), which suggests no cloud-controller-manager is involved.
  - It creates an SQS interruption queue but no EventBridge rules feeding it, so the queue receives nothing.
- Karpenter's compatibility matrix (`website/content/en/docs/upgrading/compatibility.md`): Kubernetes 1.36 needs Karpenter **≥ 1.13**. Latest release: **v1.15.4**.

**Talos v1.14.8 source** (read 2026-12-13)

| Behaviour | Where | Detail |
|---|---|---|
| Reads the AWS provider ID but does not pass it to the kubelet | `platform/aws/aws.go:256` | Builds `ProviderID: aws:///<az>/<instance-id>` into platform metadata only. Nothing in `controllers/k8s` passes it to the kubelet. Nodes register with an empty `spec.providerID`. |
| `--cloud-provider=external` on the kubelet | `controllers/k8s/kubelet_spec.go:145` | Set when `cluster.externalCloudProvider.enabled`, "to get the node properly tainted so that it gets picked up by the external CCM". The API server and controller manager get the same flag (`control_plane_final.go`). |
| Hostname from instance metadata | `platform/aws/aws.go:167` | Parsed as an FQDN. |
| Node name is the short hostname | `controllers/k8s/nodename.go:101` | Uses the FQDN only with `machine.kubelet.registerWithFQDN: true`. |
| Inline manifest apply order and retries | `controllers/k8s/manifest_apply.go:240` | Sorts namespaces first, then CRDs, then everything else. On error the controller fails and is restarted with backoff, so CRs listed after their CRDs get applied on a later pass. |
| Talos reads machine config from EC2 user data on AWS | | Standard Talos-on-AWS boot. |

**Karpenter and the cloud-controller-manager**

- Karpenter links a `Node` to the `NodeClaim` and instance it launched through `spec.providerID`.
- Talos does not set it (above).
- A user-data config cannot set it either, because one config is shared by every node a NodePool launches and cannot contain the instance ID.
- So something in the cluster must set it. That is the AWS cloud-controller-manager's node controller.
- The CCM looks up nodes that have no provider ID by EC2 private DNS name (`ip-10-20-10-136.us-west-2.compute.internal`). Talos registers the short name, so `registerWithFQDN: true` is expected to be needed. This is my reading of the CCM code path and is not yet verified on a node.
- AWS CCM releases are tied to the Kubernetes minor version. **v1.36.2** is the latest for 1.36.
- The upstream Helm chart (`charts/aws-cloud-controller-manager`, chart 0.0.12) still defaults to appVersion v1.35.0, so the image tag must be set explicitly.

### What exists already

- The worker security group: kubelet, Cilium VXLAN and health checks, Talos 50001, and 6443 to the control plane (ADR 010 §1).
- Private subnets with NAT egress in every AZ.
- `talos_machine_secrets` in state, which can produce a worker config.
- IMDSv2 with hop limit 1 on all instances.
- The control plane has **no** IAM role.

## Decision

### 1. Install the AWS cloud-controller-manager (phase 1)

- **Talos:** `cluster.externalCloudProvider.enabled: true` and `machine.kubelet.registerWithFQDN: true` on all nodes.
- **Install:** render the chart with `helm_template` into a `KubeInlineManifestConfig` document, the same mechanism as Cilium (ADR 009/010). New module `modules/aws-ccm`.
- **Pins:** image `registry.k8s.io/provider-aws/cloud-controller-manager:v1.36.2`; chart from `https://kubernetes.github.io/cloud-provider-aws`, pinned.
- **Placement:** runs as the chart's DaemonSet on control plane nodes with `hostNetwork`, so it can reach IMDS with hop limit 1. Leader election means one is active in HA.
- **IAM:** the control plane gets an instance profile for the first time (`modules/compute`: new `iam_instance_profile` input). The role holds the CCM control-plane policy from the cloud-provider-aws docs, trimmed to what the cluster uses: describe calls, node lifecycle and tags; the load balancer actions stay in, because `Service type=LoadBalancer` is the next consumer.
- **Tags:** `kubernetes.io/cluster/<cluster_name> = owned` on the VPC subnets, the security groups and the control plane instances. The CCM uses them to find the cluster's resources.

What this gives on its own: provider IDs and zone/instance-type labels on every node, which Karpenter needs, and `Service type=LoadBalancer`. EBS volumes are a separate driver (the EBS CSI driver), not part of this ADR.

### 2. Karpenter on the control plane (phase 2)

**Placement.** The firm rule is that Karpenter must never run on nodes it manages: it could remove its own node, and nothing would be left to launch a replacement. The options:

- **Fargate:** what EKS uses. Not available outside EKS.
- **A dedicated system node group:** works, but adds an Auto Scaling group, a launch template and IAM only to host Karpenter.
- **The control plane:** these nodes already exist, Terraform manages them and Karpenter can never remove them. kOps does the same, and so does Sidero's guide. **Chosen.**

On the control plane, Karpenter runs with:
- A control-plane toleration and node selector.
- `priorityClassName: system-cluster-critical`.
- `hostNetwork: true`, needed for IMDS with hop limit 1. Its metrics and health ports, 8080/8081 by default, must not collide with other host-network pods; to be checked when rendering.
- Requests of about 1 CPU / 1 GiB.
- Replicas from `modules/cluster/locals.tf`: 1 non-HA, 2 HA with anti-affinity. It uses leader election.

**Install.**
- Karpenter **v1.15.4**, rendered with `helm_template` from `oci://public.ecr.aws/karpenter/karpenter`, CRDs included, into a `KubeInlineManifestConfig`. New module `modules/karpenter`.
- Settings: `clusterName`, `clusterEndpoint = https://api.<cluster_name>.internal:6443` (ADR 008), `interruptionQueue`.
- Talos applies CRDs before CRs and retries on failure (verified above), so the `EC2NodeClass` and `NodePool` can be inline manifests too.

**`EC2NodeClass`.**
- `amiFamily: Custom`.
- `amiSelectorTerms` with the same stock Talos AMI ID the control plane uses (`data.aws_ami.talos`). No custom AMIs.
- `userData`: the Talos **worker** machine config (`data.talos_machine_configuration` type `worker`, same secrets, same patches as the control plane where they apply). With `Custom`, Karpenter passes user data through without changes.
- `subnetSelectorTerms` / `securityGroupSelectorTerms`: `karpenter.sh/discovery = <cluster_name>` tags on the private subnets and the **worker** security group.
- `instanceProfile`: a separate worker instance profile.
- `metadataOptions`: IMDSv2, hop limit 1.

**`NodePool`.**
- `amd64` only, because the Talos AMI lookup is `amd64`.
- `on-demand` only, the same choice as the control plane (ADR 006 superseded). Spot is a later, separate decision.
- A CPU limit from `locals.tf`: 8 vCPU non-HA, 32 vCPU HA. Not a variable, per ADR 010's "prefer no option"; change the local if a real need appears.
- `consolidationPolicy: WhenEmptyOrUnderutilized`.

**AWS side, in Terraform:**
- **Karpenter controller policy** on the control plane role: EC2 fleet/launch template/run/terminate scoped by the `karpenter.sh/discovery` and cluster tags, `iam:PassRole` for the worker role only, `pricing:GetProducts`, `ssm:GetParameter` (AMI lookups), SQS read and delete on its queue.
  - The worker instance profile is created by Terraform and named in the `EC2NodeClass`, so Karpenter needs no `iam:CreateInstanceProfile`.
- **Worker role:** ECR read-only and nothing else. Talos workers need no AWS API access themselves.
- **Interruption handling:** an SQS queue plus the EventBridge rules that feed it: spot interruption, rebalance recommendation, instance state change, AWS Health scheduled change. Without the rules the queue is useless (the gap in Sidero's guide).

### 3. No static worker group

Karpenter's NodePool is the only source of workers. A static group would be a second way to run workers, with its own module and variable, and would remain after Karpenter works.

### 4. Upgrades stay as in ADR 009

All three charts (Cilium, CCM, Karpenter) and the Karpenter CRs are Talos inline manifests. Talos only creates inline manifests at bootstrap. Changes go out with `make apply` followed by `talosctl upgrade-k8s --to <current version>`.

## Plan

**Phase 1, CCM:**
- **New:** `modules/aws-ccm`.
- **Changed:**
  - `modules/compute`: instance profile input.
  - `modules/cluster`: wiring, and an IAM role for the control plane in a new `iam.tf`.
  - `modules/network` and `modules/security`: cluster tags.
  - `modules/talos-bootstrap`: `registerWithFQDN` and external cloud provider patch.
  - Docs.
- **Deploy dev:** destroy and re-create, not in place. See "Blast radius".
- **Check:**
  - nodes have `spec.providerID` and zone labels;
  - there's no `node.cloudprovider.kubernetes.io/uninitialized` taint left;
  - `talosctl health` passes.

**Phase 2, Karpenter:**
- **New:** `modules/karpenter`.
- **Changed:**
  - `modules/talos-bootstrap`: outputs the worker machine config.
  - `modules/cluster`: locals and wiring.
  - Docs.
- **Deploy:** `make plan`/`apply`, then `talosctl upgrade-k8s` on dev (in place: only adds manifests).
- **Check:** scale a test deployment, then confirm:
  - a NodeClaim appears;
  - the instance boots Talos and joins;
  - the CCM initializes it;
  - the pods schedule;
  - consolidation removes the node after scale-down;
  - `hubble-generate-certs` completes.

The worker config comes from `talos_machine_secrets` inside `talos-bootstrap` and feeds the Karpenter manifest, which feeds the control plane config. Terraform builds its dependency graph from individual resources and module outputs, not whole modules, so this is not a cycle. `make validate` confirms it.

### Blast radius

- **Phase 1 changes the machine config of an existing control plane node.**
  - Turning on `externalCloudProvider` and `registerWithFQDN` on a running node renames it, because the node name changes from short to FQDN. It also switches the control plane components to `--cloud-provider=external` on a node that registered without the taint.
  - Talos can apply this in place, but the old `Node` object stays behind, and etcd membership is tied to the hostname.
  - dev holds nothing yet, so the clean path is `make destroy ENV=dev` and a fresh `make apply`. The cluster PKI changes, and new credentials are written.
  - Prod is not deployed, so it starts with the final config.
- **Adding an instance profile to an existing instance** is an in-place change (`aws_instance.iam_instance_profile` is updatable).

### Phase 1 implementation notes (2026-12-13)

- **Talos 1.14 layout:** `registerWithFQDN` lives in the `KubeNodeConfig` document. Talos's docs say it is "required in clouds like AWS". `externalCloudProvider` is still a v1alpha1 field. The old `machine.kubelet.registerWithFQDN` is rejected ("kubelet config is already set in v1alpha1 config"). Verified with `talosctl machineconfig patch` and `validate --mode cloud --strict` (v1.14.8) on control plane and worker configs.
- **Hostname precedence, verified in source:** Talos 1.14 generates `HostnameConfig auto: stable`. That is the *default* layer, and the AWS metadata hostname is the *platform* layer, which wins (`network/configlayer.go`, `hostname_merge.go`). So nodes register as `ip-…​.us-west-2.compute.internal`, which is what the CCM looks up.
- **Chart:** `aws-cloud-controller-manager` 0.0.12 (latest, 2026-09-22) still defaults to image v1.35.0, so the tag is pinned to v1.36.2 in `modules/aws-ccm/locals.tf`. A precondition fails the plan if its minor version differs from `kubernetes_version`. The chart's `hostNetworking` value is off by default and is set here.
- **Two patches:** `talos_node_patch` for every node, `talos_manifest_patch` for control plane only. Phase 2 needs this split: the worker config is 3.2 KB without manifests. With them it would exceed EC2's 16 KB user-data limit; the control plane config is 85 KB.
- **IAM:** the upstream control plane policy, minus volume, route and KMS actions (see `modules/aws-ccm/iam.tf`).
- **Tags:**
  - `kubernetes.io/cluster/<name> = owned` comes from the provider `default_tags`, so it is on every resource.
  - Each node has exactly one security group, so the CCM's "one tagged SG per instance" rule for load balancers holds.
  - Subnets have the ELB role tags.
- **Local check:** rendered the CCM and Cilium into real Talos configs (scratch root, chart from the GitHub release because the sandbox firewall blocks `kubernetes.github.io`). Both configs validate. A second plan was clean, so the render is stable. A mismatched Kubernetes minor fails the precondition.
- **Verified on the dev rebuild (owner, 2026-12-13):**
  - the node name is the FQDN;
  - `spec.providerID` is set;
  - the uninitialized taint is gone;
  - CoreDNS is Running;
  - CCM logs show no AccessDenied.

### Phase 2 implementation notes (2026-12-13)

**Changes from the plan above**
- **Worker role has no policies.** The plan said ECR read-only, but Talos workers have no ECR credential provider or SSM agent, so the permission would be unused. The role exists only because Karpenter needs an instance profile.
- **Kubelet taint `karpenter.sh/unregistered:NoExecute`.** Karpenter's docs require it for the Custom AMI family ("Karpenter will fail to register nodes that do not have this taint").
  - It is set through `KubeletConfig.config.registerWithTaints`, not `KubeNodeConfig.taints`.
  - Talos keeps applying `KubeNodeConfig` taints after registration (`kubelet_spec.go`: "NodeApplyController will take ownership of the taint"), which would fight Karpenter removing it.
  - `registerWithTaints` is not in Talos's protected kubelet fields (`pkg/machinery/kubelet`).
- **Explicit root volume:** 20 GiB gp3, encrypted, on the AMI's root device name. The Custom family has no default block device.
- **Controller policy is a managed policy** (`<cluster>-karpenter-controller`, 4,092 characters minified; the limit is 6,144), not inline. Inline policies on one role share 10,240 characters with the CCM's.
- **One more EventBridge rule.** Karpenter's reference adds "EC2 Capacity Reservation Instance Interruption Warning" to the four rules in the plan.

**Checked in Karpenter's source**
- **Non-EKS mode:** `eksControlPlane` defaults to false. With `clusterEndpoint` set, `ResolveClusterEndpoint` returns early and makes no EKS call. The version provider only calls EKS in EKS mode.
- **Tags:** `GetTags` always adds `kubernetes.io/cluster/<name>`, `karpenter.sh/nodepool` and `eks:eks-cluster-name`. So the reference IAM conditions are kept unchanged, minus EKS DescribeCluster, zonal shift and instance-profile creation.

**Local render** (scratch root; the chart came from the v1.15.4 source tag because the sandbox firewall blocks public ECR's CDN, and the owner's machine uses the published OCI chart)
- **Both configs validate** with `talosctl validate --mode cloud --strict`.
- **Control plane inline manifests:** `cilium`, `aws-cloud-controller-manager`, `karpenter` (with 5 CRDs) and `karpenter-nodepool`.
- **Worker config:** 3.3 KB, no manifests. Carries `externalCloudProvider`, `registerWithFQDN` and the unregistered taint.
- **Karpenter Deployment:** host network, `dnsPolicy: Default`, control plane selector and toleration. Ports 8080/8081 don't collide with Cilium, the CCM or Talos.
- **Stable render:** a second plan showed no changes.

**To verify on deploy**
- The controller starts with no `AccessDenied`.
- A NodeClaim launches.
- The instance joins as `ip-…​.compute.internal`.
- The CCM sets `providerID`, and Karpenter registers the node and removes both taints.
- Pods schedule, and consolidation removes the empty node.
- Whether Talos creates the new inline manifests on config apply, or whether `talosctl upgrade-k8s` is needed (ADR 009 says create-only at bootstrap).

### First phase 2 deploy (2026-12-13)

**Verified**
- `t3a.xlarge` and `t3a.medium` workers launched, booted Talos from user data, and registered as `ip-…​.us-west-2.compute.internal`.
- The CCM set `providerID`, and Karpenter registered and initialized the NodeClaims. That took about 40–80 s from launch to registered.
- The NodePool CPU limit held (`all available instance types exceed limits`).
- Karpenter's own logs show no `AccessDenied`.
- **Consolidation removed the `t3a.medium`** once the xlarge had room. After the test deployment was scaled to 0, it also removed the xlarge: NodePool at 0 nodes, no NodeClaims, only the control plane left.
- **New inline manifests were created on config apply.** The Karpenter Deployment and NodePool appeared at the time of `make apply`, with no `talosctl upgrade-k8s`. Changes to *existing* objects (the fixes below) still need `upgrade-k8s`, because Talos skips objects that exist.
- **Controller restarts during `talosctl upgrade-k8s`** (5 restarts, then stable). It loses its leader lease while the only API server restarts. This is an accepted cost of non-HA.

**Found and fixed**
- **A `t3a.nano` (0.5 GiB) was chosen for a small pending pod.** Talos cannot boot on it, and the NodeClaim stayed `Unknown`. Fix: NodePool requirement `karpenter.k8s.aws/instance-memory > 2047` (Talos's recommended minimum is 2 GiB).
- **Karpenter assumed ENI-based max pods** (17 on `t3a.medium`, 58 on `t3a.xlarge`). Talos's kubelet allows 110. Fix: `EC2NodeClass.spec.kubelet.maxPods = 110`, as Karpenter's docs require for the Custom family ("must set kubelet config options to match those configured in spec.kubelet").
- **A transient `no subnets found` at controller start.** It cleared before the first launch; no change needed.

## Alternatives Considered

| Option | Why not |
|---|---|
| Static Terraform worker group (fixed count or ASG) | Simplest way to get workers, but no scaling on demand, and it stays as a second worker mechanism once Karpenter exists. Kept as the fallback if phase 2 fails. |
| Cluster Autoscaler + ASG | Officially works on non-EKS. Still needs the CCM for provider IDs, and IAM. Scales node groups instead of fitting instances to pods. The owner's stated plan is Karpenter. |
| Karpenter without the CCM | Nodes would have no `spec.providerID`, so Karpenter cannot match them to NodeClaims. User data cannot carry a per-instance ID. |
| Karpenter on a dedicated system node group | Extra ASG, launch template and IAM just to host one controller. The control plane already provides capacity Karpenter cannot remove. |
| Omni (Sidero's guide as written) | A managed service and a second control path for machine config. This project bootstraps with Terraform (ADR 005). |
| Per-pod IAM (self-hosted OIDC issuer + pod identity webhook, IRSA without EKS) | Least privilege for Karpenter and the CCM instead of a node role. More machinery: OIDC discovery in S3, a webhook, API server flags. Recorded as a later improvement. |
| Install the CCM/Karpenter with the Terraform `helm`/`kubernetes` providers against the live cluster | The providers would need a kubeconfig produced in the same apply, which is a known Terraform anti-pattern, and the apply would depend on reaching the API over Tailscale. Inline manifests keep one mechanism (ADR 009). |
| Spot workers now | Cheaper, but adds interruption behaviour to debug while the basics are new. Easy to add to the NodePool later. |

## Rationale

- **Karpenter stays the plan.** It works on Talos; Sidero's guide shows it, and the pieces it relies on from Omni are replaced here by user data and the CCM.
- **The CCM is needed anyway.** It fills the one gap Karpenter cannot (provider IDs), and it enables `Service type=LoadBalancer`.
- **Control plane placement avoids Karpenter's chicken-and-egg problem without new infrastructure.**
- **Inline manifests keep one install path for cluster add-ons.** Everything comes up in a single `make apply` and is upgraded with `talosctl upgrade-k8s`.

## Consequences

- **The control plane gets an IAM role for the first time.**
  - The CCM permissions and Karpenter's launch, terminate and PassRole rights become reachable by any host-network process on control plane nodes: Cilium, the CCM, Karpenter and Talos itself.
  - Ordinary pods cannot reach them, because of IMDS hop limit 1.
  - Narrowing this further is per-pod IAM (Alternatives).
- **The worker machine config is in the `EC2NodeClass` object and in each worker's EC2 user data.** It contains the cluster join token and CA:
  - Anyone who can read `EC2NodeClass` objects or `ec2:DescribeInstanceAttribute` user data can join a node to the cluster.
  - This is the normal Talos-on-AWS trade-off.
  - The control plane's machine config already holds all secrets.
- **dev is rebuilt for phase 1.**
- **New pins to maintain:**
  - Karpenter (must support the Kubernetes minor).
  - CCM image (must match the Kubernetes minor).
  - The CCM chart.
  - Upgrading Kubernetes now means checking Cilium, the CCM and Karpenter together.
- **Cost:**
  - Workers are on demand, up to the NodePool CPU limit.
  - SQS and EventBridge cost almost nothing.
  - Karpenter consolidation removes idle nodes.
- **`hubble-generate-certs` and anything else Pending today schedules once the first worker exists.**
- **The worker security group finally gets used.** Its rules were written for workers (ADR 010) but are untested until phase 2.
- **Not verified yet:**
  - CCM lookup by FQDN node name.
  - Karpenter's behaviour with `clusterEndpoint` on a private DNS name.
  - Host-network port collisions.
  - The exact IAM action lists, which come from upstream docs at implementation time.
  - That Karpenter-launched Talos nodes pass `NodeClaim` registration with the CCM's uninitialized taint (Karpenter v1 treats it as a known startup taint).

## Date

2026-12-13
