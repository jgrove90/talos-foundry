# AWS cloud-controller-manager (ADR 011, phase 1). Rendered locally and
# installed as a Talos inline manifest, like Cilium (ADR 009). It sets each
# node's spec.providerID (aws:///<az>/<instance-id>) and zone/instance-type
# labels, which Karpenter needs, and implements Service type=LoadBalancer.
data "helm_template" "ccm" {
  name         = "aws-cloud-controller-manager"
  namespace    = "kube-system"
  repository   = "https://kubernetes.github.io/cloud-provider-aws"
  chart        = "aws-cloud-controller-manager"
  version      = local.chart_version
  kube_version = var.kubernetes_version

  # Chart defaults kept: DaemonSet on control plane nodes, tolerations for
  # the control-plane and node.cloudprovider.kubernetes.io/uninitialized
  # taints, dnsPolicy Default.
  # - hostNetworking: IMDS hop limit is 1, so only host-network pods can
  #   reach the instance profile credentials.
  # - --configure-cloud-routes=false: Cilium routes pod traffic (VXLAN); the
  #   CCM must not touch VPC route tables.
  values = [yamlencode({
    image          = { tag = local.image_tag }
    hostNetworking = true
    args = [
      "--v=2",
      "--cloud-provider=aws",
      "--cluster-name=${var.cluster_name}",
      "--configure-cloud-routes=false",
    ]
  })]

  lifecycle {
    precondition {
      condition     = regex("^v([0-9]+\\.[0-9]+)", local.image_tag)[0] == regex("^([0-9]+\\.[0-9]+)", var.kubernetes_version)[0]
      error_message = "The AWS CCM image (${local.image_tag}) must match the Kubernetes minor version (${var.kubernetes_version}). Bump image_tag in modules/aws-ccm/locals.tf."
    }
  }
}
