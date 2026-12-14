data "talos_machine_configuration" "controlplane" {
  cluster_name       = var.cluster_name
  machine_type       = "controlplane"
  cluster_endpoint   = var.cluster_endpoint
  machine_secrets    = talos_machine_secrets.this.machine_secrets
  talos_version      = var.talos_version
  kubernetes_version = var.kubernetes_version
  config_patches     = var.config_patches
}

# Worker config: not applied by Terraform. Karpenter passes it to new
# instances as EC2 user data (ADR 011 phase 2); Talos reads it at boot.
data "talos_machine_configuration" "worker" {
  cluster_name       = var.cluster_name
  machine_type       = "worker"
  cluster_endpoint   = var.cluster_endpoint
  machine_secrets    = talos_machine_secrets.this.machine_secrets
  talos_version      = var.talos_version
  kubernetes_version = var.kubernetes_version
  config_patches     = var.worker_config_patches
}

data "talos_client_configuration" "this" {
  cluster_name         = var.cluster_name
  client_configuration = talos_machine_secrets.this.client_configuration
  nodes                = local.control_plane_nodes
  # All control planes: talosctl fails over between endpoints on its own.
  # IPs rather than the DNS name, because Talos does not add the cluster
  # endpoint to the Talos API certificate SANs (ADR 008).
  endpoints = local.control_plane_nodes
}
