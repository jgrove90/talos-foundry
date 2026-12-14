locals {
  # The CCM is released per Kubernetes minor: bump image_tag together with
  # kubernetes_version (the precondition in main.tf enforces the minor).
  # The chart lags behind (0.0.12 defaults to v1.35.0), so the tag is set
  # explicitly.
  chart_version = "0.0.12"
  image_tag     = "v1.36.2"
}
