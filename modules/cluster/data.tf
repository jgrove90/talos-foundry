data "aws_region" "current" {}

# Exact Talos release (ADR 007). Only used when an instance is created.
data "aws_ami" "talos" {
  owners = ["540036508848"] # Sidero Labs

  filter {
    name   = "name"
    values = ["talos-${var.talos_version}-${data.aws_region.current.region}-amd64"]
  }

  filter {
    name   = "architecture"
    values = ["x86_64"]
  }
}

data "aws_ami" "al2023" {
  most_recent = true
  owners      = ["137112412989"] # Amazon

  filter {
    name   = "name"
    values = ["al2023-ami-2023.*-x86_64"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}
