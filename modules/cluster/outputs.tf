output "control_plane_private_ips" {
  description = "Control plane private IPs."
  value       = module.control_plane.private_ips
}

output "cluster_endpoint" {
  description = "Kubernetes API endpoint."
  value       = "https://${module.private_dns.api_fqdn}:6443"
}

output "tailscale_router_instance_ids" {
  description = "Router instance IDs, for `aws ssm start-session --target <id>`."
  value       = module.tailscale_router.instance_ids
}

output "talosconfig" {
  description = "talosconfig content."
  value       = module.talos_bootstrap.talosconfig
  sensitive   = true
}

output "kubeconfig" {
  description = "Admin kubeconfig content."
  value       = module.talos_bootstrap.kubeconfig_raw
  sensitive   = true
}
