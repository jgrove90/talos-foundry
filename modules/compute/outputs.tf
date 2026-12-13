output "private_ips" {
  description = "Private IPs of the control plane nodes, in index order."
  value       = aws_instance.control_plane[*].private_ip
}

output "instance_ids" {
  description = "Instance IDs of the control plane nodes."
  value       = aws_instance.control_plane[*].id
}
