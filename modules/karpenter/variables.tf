variable "cluster_name" {
  description = "Cluster name: Karpenter settings.clusterName, discovery tags, IAM conditions, queue name."
  type        = string
}

variable "cluster_endpoint" {
  description = "Kubernetes API URL. Setting it keeps Karpenter from calling the EKS API (this is not EKS)."
  type        = string
}

variable "kubernetes_version" {
  description = "Kubernetes version the chart is rendered for (X.Y.Z)."
  type        = string
}

variable "replicas" {
  description = "Karpenter controller replicas: 1 per control plane node at most (hostname anti-affinity). Leader election keeps one active."
  type        = number
}

variable "cpu_limit" {
  description = "Most vCPUs the NodePool may run in total. Caps cost."
  type        = number
}

variable "ami_id" {
  description = "Talos AMI for workers (the same one the control plane launched with)."
  type        = string
}

variable "root_device_name" {
  description = "Root device name of the Talos AMI (the Custom AMI family has no default block device mapping)."
  type        = string
}

variable "worker_user_data" {
  description = "Talos worker machine config, passed to new instances as EC2 user data."
  type        = string
  sensitive   = true
}
