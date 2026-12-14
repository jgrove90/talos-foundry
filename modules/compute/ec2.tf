# No user data: nodes boot into Talos maintenance mode and receive their
# machine config from the talos-bootstrap module over the Talos API.
# The instance profile is for the AWS CCM running on these nodes (ADR 011).
resource "aws_instance" "control_plane" {
  count = var.node_count

  ami                    = var.ami_id
  instance_type          = var.instance_type
  subnet_id              = var.subnet_ids[count.index]
  vpc_security_group_ids = [var.security_group_id]
  iam_instance_profile   = var.iam_instance_profile

  metadata_options {
    http_tokens   = "required"
    http_endpoint = "enabled"
  }

  tags = {
    Name = "${var.name}-cp-${count.index}"
    Role = "control-plane"
  }

  # Talos upgrades happen in place (`talosctl upgrade`), so the running OS
  # version diverges from the launch AMI by design. Without this, bumping the
  # AMI would replace nodes and destroy their etcd data.
  lifecycle {
    ignore_changes = [ami]
  }
}
