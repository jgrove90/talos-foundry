# Keep this in each environment directory to avoid hidden cross-folder coupling.
data "aws_region" "current" {}

# Pin the exact Talos release. A "talos-*" wildcard with most_recent picks up
# whatever Sidero Labs published last (including alphas), and because an AMI
# change forces EC2 replacement, that would replace every control plane node.
# Upgrade running nodes with `talosctl upgrade`, not by changing this.
data "aws_ami" "talos" {
  owners = ["540036508848"] # Sidero Labs account

  filter {
    name   = "name"
    values = ["talos-${var.talos_version}-${data.aws_region.current.region}-amd64"]
  }

  filter {
    name   = "architecture"
    values = ["x86_64"]
  }
}

# Data source to get a Linux AMI for the Tailscale router
data "aws_ami" "tailscale_router" {
  most_recent = true
  owners      = ["137112412989"] # Amazon Linux

  filter {
    name   = "name"
    values = ["al2023-ami-2023.*-x86_64"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}
