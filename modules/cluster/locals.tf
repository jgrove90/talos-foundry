# The single switch (ADR 010): everything that differs between HA and non-HA.
locals {
  az_count                 = var.high_availability ? 3 : 1
  control_plane_count      = local.az_count
  router_count             = var.high_availability ? 2 : 1
  cilium_operator_replicas = var.high_availability ? 2 : 1
  karpenter_replicas       = var.high_availability ? 2 : 1
  # Most vCPUs Karpenter may run in workers (cost cap). Not a variable: change
  # it here if a real need appears (ADR 010: prefer no option).
  karpenter_cpu_limit         = var.high_availability ? 32 : 8
  control_plane_instance_type = "t3.medium"

  # Machine config contract (vX.Y) derived from the release so they cannot drift.
  talos_config_contract = regex("^v[0-9]+\\.[0-9]+", var.talos_version)

  # Private zone holding the Kubernetes API record (ADR 008).
  private_dns_zone = "${var.cluster_name}.internal"
}
