# Strict security groups are the only mode (ADR 010). No group has an
# allow-all egress rule; see sg-rules-egress.tf.

resource "aws_security_group" "control_plane" {
  name        = "${var.name}-control-plane"
  description = "Talos control plane nodes"
  vpc_id      = var.vpc_id

  tags = { Name = "${var.name}-control-plane" }
}

# Attached by Karpenter to the workers it launches, found through the
# karpenter.sh/discovery tag (ADR 011). It must stay the only tagged group on
# a worker: the AWS CCM expects exactly one cluster-tagged SG per instance.
resource "aws_security_group" "worker" {
  name        = "${var.name}-worker"
  description = "Talos worker nodes"
  vpc_id      = var.vpc_id

  tags = {
    Name                     = "${var.name}-worker"
    "karpenter.sh/discovery" = var.name
  }
}

resource "aws_security_group" "tailscale_router" {
  name        = "${var.name}-tailscale-router"
  description = "Tailscale subnet routers (no inbound rules)"
  vpc_id      = var.vpc_id

  tags = { Name = "${var.name}-tailscale-router" }
}
