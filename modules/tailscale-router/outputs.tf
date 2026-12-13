output "instance_ids" {
  description = "Router instance IDs (for `aws ssm start-session --target ...`)."
  value       = aws_instance.router[*].id
}

output "routes_approved" {
  description = "Set once every router is in the tailnet with its VPC route approved. Depend on this before talking to private IPs."
  value       = [for r in tailscale_device_subnet_routes.router : r.id]
}
