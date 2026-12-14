output "bootstrap_node" {
  description = "Control plane node used for bootstrap and kubeconfig retrieval."
  value       = local.bootstrap_node
}

output "talosconfig" {
  description = "Generated talosconfig content for cluster administration."
  value       = data.talos_client_configuration.this.talos_config
  sensitive   = true
}

output "kubeconfig_raw" {
  description = "Generated kubeconfig content retrieved from the bootstrapped cluster."
  value       = talos_cluster_kubeconfig.this.kubeconfig_raw
  sensitive   = true
}

output "worker_machine_configuration" {
  description = "Worker machine config (contains the cluster join token and CA). Used as Karpenter user data."
  value       = data.talos_machine_configuration.worker.machine_configuration
  sensitive   = true
}
