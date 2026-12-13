# Private hosted zone: only resolvable from inside the associated VPC (and from
# tailnet clients via Tailscale split DNS pointed at the VPC resolver).
resource "aws_route53_zone" "this" {
  name    = var.zone_name
  comment = "Private zone for ${var.zone_name} (managed by talos-foundry)"

  vpc {
    vpc_id = var.vpc_id
  }

  tags = merge(var.common_tags, {
    Name = var.zone_name
  })
}

# Stable Kubernetes API endpoint (ADR 008). One A value per control plane node;
# clients try the next address if one is down, and nodes use KubePrism.
resource "aws_route53_record" "api" {
  zone_id = aws_route53_zone.this.zone_id
  name    = "${var.api_record_name}.${var.zone_name}"
  type    = "A"
  ttl     = var.api_record_ttl
  records = var.api_ips
}
