output "control_plane_private_ips" {
  description = "Control plane private IPs."
  value       = module.cluster.control_plane_private_ips
}

output "cluster_endpoint" {
  description = "Kubernetes API endpoint."
  value       = module.cluster.cluster_endpoint
}

output "tailscale_router_instance_ids" {
  description = "Router instance IDs, for `aws ssm start-session --target <id>`."
  value       = module.cluster.tailscale_router_instance_ids
}

output "talosconfig" {
  description = "talosconfig content (also written to credentials/)."
  value       = module.cluster.talosconfig
  sensitive   = true
}

output "kubeconfig" {
  description = "Admin kubeconfig content (also written to credentials/)."
  value       = module.cluster.kubeconfig
  sensitive   = true
}
