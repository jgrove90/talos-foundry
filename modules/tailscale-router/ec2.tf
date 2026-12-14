resource "aws_instance" "router" {
  count = var.router_count

  ami                    = var.ami_id
  instance_type          = var.instance_type
  subnet_id              = var.subnet_ids[count.index]
  vpc_security_group_ids = [var.security_group_id]
  iam_instance_profile   = aws_iam_instance_profile.router.name
  source_dest_check      = false # it forwards traffic for the VPC CIDR

  user_data = templatefile("${path.module}/user-data.sh.tpl", {
    auth_key         = tailscale_tailnet_key.router[count.index].key
    hostname         = local.hostnames[count.index]
    advertise_routes = var.vpc_cidr_block
    tag              = local.tag
  })

  metadata_options {
    http_tokens   = "required"
    http_endpoint = "enabled"
  }

  tags = {
    Name = local.hostnames[count.index]
    Role = "tailscale-router"
  }

  # ami: the lookup is most_recent; replacing a router mid-apply would cut
  # Terraform's path to the Talos nodes.
  # user_data: it only runs on first boot, so changing it does nothing to a
  # running router.
  # To pick up either, replace deliberately:
  #   terraform apply -replace='module.cluster.module.tailscale_router.aws_instance.router[0]'
  lifecycle {
    ignore_changes = [ami, user_data]
  }
}
