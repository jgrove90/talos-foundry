locals {
  # Karpenter >= 1.13 supports Kubernetes 1.36 (compatibility matrix).
  chart_version = "1.15.4"

  node_class_name = "talos"

  # The provider's default_tags for the instances Karpenter launches (it does
  # not see Terraform's tags). kubernetes.io/cluster/* is dropped: Karpenter
  # sets it itself and rejects it in spec.tags.
  node_tags = merge(
    { for k, v in data.aws_default_tags.this.tags : k => v if !startswith(k, "kubernetes.io/cluster/") },
    { ManagedBy = "karpenter", Role = "worker" },
  )
}
