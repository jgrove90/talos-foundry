output "zone_id" {
  description = "ID of the private hosted zone."
  value       = aws_route53_zone.this.zone_id
}

output "zone_name" {
  description = "Name of the private hosted zone."
  value       = aws_route53_zone.this.name
}

output "api_fqdn" {
  description = "Fully qualified name of the Kubernetes API record. Referencing the record keeps consumers ordered after it exists."
  value       = aws_route53_record.api.name
}
