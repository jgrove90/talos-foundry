module "network" {
  source = "../network"

  name       = var.cluster_name
  cidr_block = var.vpc_cidr_block
  az_count   = local.az_count
}

module "security" {
  source = "../security"

  name           = var.cluster_name
  vpc_id         = module.network.vpc_id
  vpc_cidr_block = var.vpc_cidr_block
}

module "control_plane" {
  source = "../compute"

  name                 = var.cluster_name
  subnet_ids           = module.network.private_subnet_ids
  node_count           = local.control_plane_count
  instance_type        = local.control_plane_instance_type
  ami_id               = data.aws_ami.talos.id
  security_group_id    = module.security.control_plane_sg_id
  iam_instance_profile = aws_iam_instance_profile.control_plane.name
}

# Stable Kubernetes API endpoint (ADR 008)
module "private_dns" {
  source = "../private-dns"

  zone_name = local.private_dns_zone
  vpc_id    = module.network.vpc_id
  api_ips   = module.control_plane.private_ips
}

# Terraform's and operators' path to the private nodes (ADR 002, ADR 010)
module "tailscale_router" {
  source = "../tailscale-router"

  name              = var.cluster_name
  router_count      = local.router_count
  subnet_ids        = module.network.private_subnet_ids
  vpc_cidr_block    = var.vpc_cidr_block
  security_group_id = module.security.tailscale_router_sg_id
  ami_id            = data.aws_ami.al2023.id
  split_dns_domain  = module.private_dns.zone_name
}

# CNI + kube-proxy replacement (ADR 009)
module "cilium" {
  source = "../cilium"

  cilium_version     = var.cilium_version
  kubernetes_version = var.kubernetes_version
  operator_replicas  = local.cilium_operator_replicas
}

# Provider IDs and zone labels for nodes, Service type=LoadBalancer (ADR 011)
module "aws_ccm" {
  source = "../aws-ccm"

  cluster_name       = var.cluster_name
  kubernetes_version = var.kubernetes_version
}

# Worker nodes on demand (ADR 011 phase 2)
module "karpenter" {
  source = "../karpenter"

  cluster_name       = var.cluster_name
  cluster_endpoint   = "https://${module.private_dns.api_fqdn}:6443"
  kubernetes_version = var.kubernetes_version
  replicas           = local.karpenter_replicas
  cpu_limit          = local.karpenter_cpu_limit
  ami_id             = data.aws_ami.talos.id
  root_device_name   = data.aws_ami.talos.root_device_name
  worker_user_data   = module.talos_bootstrap.worker_machine_configuration
}

module "talos_bootstrap" {
  source = "../talos-bootstrap"

  cluster_name        = var.cluster_name
  control_plane_nodes = module.control_plane.private_ips
  cluster_endpoint    = "https://${module.private_dns.api_fqdn}:6443"
  talos_version       = local.talos_config_contract
  kubernetes_version  = var.kubernetes_version
  config_patches = [
    module.cilium.talos_config_patch,
    module.aws_ccm.talos_node_patch,
    module.aws_ccm.talos_manifest_patch,
    module.karpenter.talos_manifest_patch,
  ]
  # No Cilium patch for workers: it only carries cluster-wide manifests,
  # which the control plane applies.
  worker_config_patches = [
    module.aws_ccm.talos_node_patch,
    module.karpenter.talos_worker_patch,
  ]
  network_ready     = module.tailscale_router.routes_approved
  config_output_dir = var.credentials_dir
}
