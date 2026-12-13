# Operator and Terraform traffic arrives through a Tailscale subnet router,
# which SNATs it to the router's private IP. So "from the tailnet" means
# "from the router security group" here.

# --- control plane ---------------------------------------------------------

resource "aws_security_group_rule" "cp_from_cp" {
  description              = "All traffic between control plane nodes (etcd, kubelet, Talos API, Cilium)"
  type                     = "ingress"
  protocol                 = "-1"
  from_port                = 0
  to_port                  = 0
  security_group_id        = aws_security_group.control_plane.id
  source_security_group_id = aws_security_group.control_plane.id
}

resource "aws_security_group_rule" "cp_kube_api_from_router" {
  description              = "Kubernetes API from the tailnet"
  type                     = "ingress"
  protocol                 = "tcp"
  from_port                = 6443
  to_port                  = 6443
  security_group_id        = aws_security_group.control_plane.id
  source_security_group_id = aws_security_group.tailscale_router.id
}

resource "aws_security_group_rule" "cp_talos_api_from_router" {
  description              = "Talos API (apid) from the tailnet"
  type                     = "ingress"
  protocol                 = "tcp"
  from_port                = 50000
  to_port                  = 50000
  security_group_id        = aws_security_group.control_plane.id
  source_security_group_id = aws_security_group.tailscale_router.id
}

resource "aws_security_group_rule" "cp_kube_api_from_worker" {
  description              = "Kubernetes API from workers"
  type                     = "ingress"
  protocol                 = "tcp"
  from_port                = 6443
  to_port                  = 6443
  security_group_id        = aws_security_group.control_plane.id
  source_security_group_id = aws_security_group.worker.id
}

resource "aws_security_group_rule" "cp_trustd_from_worker" {
  description              = "Talos trustd from workers (certificate issuance when joining)"
  type                     = "ingress"
  protocol                 = "tcp"
  from_port                = 50001
  to_port                  = 50001
  security_group_id        = aws_security_group.control_plane.id
  source_security_group_id = aws_security_group.worker.id
}

resource "aws_security_group_rule" "cp_cilium_from_worker" {
  for_each = local.cilium_ports

  description              = "${each.value.description} from workers"
  type                     = "ingress"
  protocol                 = each.value.protocol
  from_port                = each.value.from_port
  to_port                  = each.value.to_port
  security_group_id        = aws_security_group.control_plane.id
  source_security_group_id = aws_security_group.worker.id
}

# --- workers ---------------------------------------------------------------

resource "aws_security_group_rule" "worker_from_worker" {
  description              = "All traffic between workers"
  type                     = "ingress"
  protocol                 = "-1"
  from_port                = 0
  to_port                  = 0
  security_group_id        = aws_security_group.worker.id
  source_security_group_id = aws_security_group.worker.id
}

resource "aws_security_group_rule" "worker_kubelet_from_cp" {
  description              = "Kubelet API from the control plane (logs, exec, metrics)"
  type                     = "ingress"
  protocol                 = "tcp"
  from_port                = 10250
  to_port                  = 10250
  security_group_id        = aws_security_group.worker.id
  source_security_group_id = aws_security_group.control_plane.id
}

resource "aws_security_group_rule" "worker_talos_api_from_cp" {
  description              = "Talos API from the control plane (talosctl proxies worker requests through control plane apid)"
  type                     = "ingress"
  protocol                 = "tcp"
  from_port                = 50000
  to_port                  = 50000
  security_group_id        = aws_security_group.worker.id
  source_security_group_id = aws_security_group.control_plane.id
}

resource "aws_security_group_rule" "worker_cilium_from_cp" {
  for_each = local.cilium_ports

  description              = "${each.value.description} from the control plane"
  type                     = "ingress"
  protocol                 = each.value.protocol
  from_port                = each.value.from_port
  to_port                  = each.value.to_port
  security_group_id        = aws_security_group.worker.id
  source_security_group_id = aws_security_group.control_plane.id
}

# --- tailscale router ------------------------------------------------------
# No ingress rules: the router only makes outbound connections.
