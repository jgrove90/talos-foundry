# Control plane role (ADR 011). Talos itself needs no AWS access; the CCM
# and Karpenter run on the control plane with hostNetwork and
# use these credentials through IMDS. Ordinary pods cannot reach IMDS
# (hop limit 1).
resource "aws_iam_role" "control_plane" {
  name = "${var.cluster_name}-control-plane"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "control_plane_ccm" {
  name   = "aws-cloud-controller-manager"
  role   = aws_iam_role.control_plane.id
  policy = module.aws_ccm.iam_policy_json
}

resource "aws_iam_instance_profile" "control_plane" {
  name = "${var.cluster_name}-control-plane"
  role = aws_iam_role.control_plane.name
}

# Managed policy rather than inline: inline policies on one role share a
# 10,240-character limit, and Karpenter's is large.
resource "aws_iam_policy" "karpenter_controller" {
  name        = "${var.cluster_name}-karpenter-controller"
  description = "Karpenter controller running on the ${var.cluster_name} control plane"
  policy      = module.karpenter.controller_policy_json
}

resource "aws_iam_role_policy_attachment" "control_plane_karpenter" {
  role       = aws_iam_role.control_plane.name
  policy_arn = aws_iam_policy.karpenter_controller.arn
}
