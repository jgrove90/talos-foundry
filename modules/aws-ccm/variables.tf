variable "cluster_name" {
  description = "Cluster name. Must match the kubernetes.io/cluster/<name> tag on the cluster's AWS resources."
  type        = string
}

variable "kubernetes_version" {
  description = "Kubernetes version (X.Y.Z). The CCM release must have the same minor version."
  type        = string
}
