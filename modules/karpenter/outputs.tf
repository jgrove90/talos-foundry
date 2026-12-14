# For the worker config only. Karpenter requires nodes from the Custom AMI
# family to register with this taint; it removes it once the node is
# registered. Set through the kubelet's own registerWithTaints, not Talos
# KubeNodeConfig.taints: Talos keeps re-applying those, which would fight
# Karpenter removing it.
output "talos_worker_patch" {
  description = "Talos patch for Karpenter workers: register with karpenter.sh/unregistered:NoExecute."
  value = yamlencode({
    apiVersion = "v1alpha1"
    kind       = "KubeletConfig"
    config = {
      registerWithTaints = [{ key = "karpenter.sh/unregistered", effect = "NoExecute" }]
    }
  })
}

# Two inline manifests: Talos applies CRDs before other objects and retries
# on errors, so the EC2NodeClass/NodePool can come with the chart's CRDs.
output "talos_manifest_patch" {
  description = "Talos patch for control plane nodes: Karpenter, its EC2NodeClass and NodePool."
  sensitive   = true # the EC2NodeClass carries the worker config
  value = join("\n---\n", [
    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "KubeInlineManifestConfig"
      name       = "karpenter"
      manifest   = data.helm_template.karpenter.manifest
    }),
    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "KubeInlineManifestConfig"
      name       = "karpenter-nodepool"
      manifest   = join("\n---\n", [yamlencode(local.ec2_node_class), yamlencode(local.node_pool)])
    }),
  ])
}

output "controller_policy_json" {
  description = "IAM policy for the Karpenter controller (attached to the control plane role)."
  value       = data.aws_iam_policy_document.controller.json
}
