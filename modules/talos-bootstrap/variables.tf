variable "cluster_name" {
  description = "Talos/Kubernetes cluster name."
  type        = string
}

variable "control_plane_nodes" {
  description = "Control plane private IPs. Terraform reaches them through the Tailscale subnet route."
  type        = list(string)

  validation {
    condition     = length(var.control_plane_nodes) > 0
    error_message = "At least one control plane node IP must be provided."
  }
}

variable "cluster_endpoint" {
  description = "Kubernetes API endpoint, e.g. https://api.talos-prod.internal:6443 (ADR 008)."
  type        = string
}

variable "talos_version" {
  description = "Talos machine config contract (vX.Y)."
  type        = string
}

variable "kubernetes_version" {
  description = "Kubernetes version installed at bootstrap, e.g. 1.36.8. Later upgrades go through `talosctl upgrade-k8s`."
  type        = string
}

variable "config_patches" {
  description = "YAML patches applied to the control plane machine config (e.g. the Cilium patch)."
  type        = list(string)
  default     = []
}

variable "worker_config_patches" {
  description = "YAML patches applied to the worker machine config (Karpenter user data). Keep manifests out: EC2 user data is limited to 16 KB."
  type        = list(string)
  default     = []
}

variable "network_ready" {
  description = "Any value that is only known once the nodes are reachable (the Tailscale router's approved routes). Config apply waits for it."
  type        = any
}

variable "config_output_dir" {
  description = "Directory where talosconfig and kubeconfig are written."
  type        = string
}
