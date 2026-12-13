# Routers get their own role, with SSM only: shell access through
# `aws ssm start-session` replaces SSH keys and needs no inbound port.
resource "aws_iam_role" "router" {
  name = "${var.name}-tailscale-router"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.router.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "router" {
  name = "${var.name}-tailscale-router"
  role = aws_iam_role.router.name
}
