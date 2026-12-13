output "vpc_id" {
  description = "VPC ID."
  value       = aws_vpc.this.id
}

output "private_subnet_ids" {
  description = "Private subnet IDs, one per AZ. Only returned once every AZ has its NAT, so instances launched into them can reach the internet on first boot."
  value       = aws_subnet.private[*].id
  depends_on  = [module.fck_nat]
}

output "availability_zones" {
  description = "AZs in use."
  value       = local.azs
}
