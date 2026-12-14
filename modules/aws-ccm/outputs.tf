# Two patches, because they go to different machines in phase 2: every node
# needs the node settings, only control plane nodes apply manifests (and the
# rendered manifests would not fit in a worker's 16 KB EC2 user data).
output "talos_node_patch" {
  description = "Talos patch for every node: external cloud provider, register with the AWS FQDN."
  value = join("\n---\n", [
    # Not yet a typed document in Talos 1.14: stays in the v1alpha1 config.
    # Sets --cloud-provider=external on kubelet, API server and controller
    # manager, so new nodes carry the uninitialized taint until the CCM
    # initializes them.
    yamlencode({ cluster = { externalCloudProvider = { enabled = true } } }),
    # The CCM finds instances by private DNS name (ip-x-x-x-x.<region>.compute.internal);
    # Talos registers the short hostname unless told otherwise.
    yamlencode({
      apiVersion       = "v1alpha1"
      kind             = "KubeNodeConfig"
      registerWithFQDN = true
    }),
  ])
}

output "talos_manifest_patch" {
  description = "Talos patch for control plane nodes: the CCM as an inline manifest."
  value = yamlencode({
    apiVersion = "v1alpha1"
    kind       = "KubeInlineManifestConfig"
    name       = "aws-cloud-controller-manager"
    manifest   = data.helm_template.ccm.manifest
  })
}

output "iam_policy_json" {
  description = "IAM policy for the control plane role."
  value       = data.aws_iam_policy_document.ccm.json
}
