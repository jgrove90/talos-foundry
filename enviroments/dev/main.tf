module "cluster" {
  source = "../../modules/cluster"

  cluster_name       = var.cluster_name
  vpc_cidr_block     = var.vpc_cidr_block
  high_availability  = var.high_availability
  talos_version      = var.talos_version
  kubernetes_version = var.kubernetes_version
  cilium_version     = var.cilium_version
  credentials_dir    = "${path.root}/credentials"
}
