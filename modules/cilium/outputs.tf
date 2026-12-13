# Talos >= 1.14 multi-document format. The legacy v1alpha1 fields
# (cluster.network.cni, cluster.proxy, cluster.inlineManifests) are deprecated
# and Talos rejects mixing them with these documents.
output "talos_config_patch" {
  description = "Talos machine config patch: removes Flannel, disables kube-proxy, installs Cilium as an inline manifest."
  value = join("\n---\n", [
    # Deleting this document is how Talos disables Flannel.
    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "KubeFlannelCNIConfig"
      "$patch"   = "delete"
    }),
    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "KubeProxyConfig"
      enabled    = false
    }),
    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "KubeInlineManifestConfig"
      name       = "cilium"
      manifest   = data.helm_template.cilium.manifest
    }),
  ])
}
