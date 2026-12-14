variable "cilium_version" {
  description = "Cilium chart version, e.g. 1.20.5."
  type        = string
}

variable "kubernetes_version" {
  description = "Kubernetes version the chart is rendered for, e.g. 1.36.8. Must match the cluster."
  type        = string
}

variable "operator_replicas" {
  description = "Cilium operator replicas. 1 on a single node (a second would stay Pending due to anti-affinity)."
  type        = number
}
