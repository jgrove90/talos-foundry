# Strict security groups are the only mode (ADR 010). No group has an
# allow-all egress rule; see sg-rules-egress.tf.

resource "aws_security_group" "control_plane" {
  name        = "${var.name}-control-plane"
  description = "Talos control plane nodes"
  vpc_id      = var.vpc_id

  tags = { Name = "${var.name}-control-plane" }
}

# Not attached to anything yet; Karpenter worker nodes will use it.
resource "aws_security_group" "worker" {
  name        = "${var.name}-worker"
  description = "Talos worker nodes"
  vpc_id      = var.vpc_id

  tags = { Name = "${var.name}-worker" }
}

resource "aws_security_group" "tailscale_router" {
  name        = "${var.name}-tailscale-router"
  description = "Tailscale subnet routers (no inbound rules)"
  vpc_id      = var.vpc_id

  tags = { Name = "${var.name}-tailscale-router" }
}
