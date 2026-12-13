output "control_plane_sg_id" {
  description = "Security group for control plane nodes."
  value       = aws_security_group.control_plane.id
}

output "worker_sg_id" {
  description = "Security group for worker nodes (for Karpenter)."
  value       = aws_security_group.worker.id
}

output "tailscale_router_sg_id" {
  description = "Security group for the Tailscale subnet routers."
  value       = aws_security_group.tailscale_router.id
}
