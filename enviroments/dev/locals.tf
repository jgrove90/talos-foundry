locals {
  high_availability           = false
  control_plane_count         = 1
  control_plane_instance_type = "t3.medium"
  use_spot                    = false
  enable_tailscale_router     = true
  tailscale_subnet_index      = 0

  common_tags = var.common_tags

  # Machine config contract (vX.Y) derived from the pinned release so they cannot drift.
  talos_config_contract = regex("^v[0-9]+\\.[0-9]+", var.talos_version)

  # Private zone holding the Kubernetes API record (ADR 008).
  private_dns_zone = "${var.cluster_name}.internal"
}
