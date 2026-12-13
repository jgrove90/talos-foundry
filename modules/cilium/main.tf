# Renders the Cilium chart locally (no cluster access) and turns it into a
# Talos machine config patch (ADR 009). Talos applies inline manifests once,
# at bootstrap; later changes reach the cluster only through
# `talosctl upgrade-k8s`.
data "helm_template" "cilium" {
  name         = "cilium"
  namespace    = "kube-system"
  repository   = "https://helm.cilium.io"
  chart        = "cilium"
  version      = var.cilium_version
  kube_version = var.kubernetes_version

  # Settings from the Talos Cilium guide, plus:
  # - kubeProxyReplacement: Cilium's eBPF datapath replaces kube-proxy.
  #   Envoy (cilium-envoy DaemonSet, chart default) handles L7 only.
  # - k8sServiceHost/Port: KubePrism, so Cilium reaches the API without
  #   kube-proxy and without DNS.
  # - hubble.tls.auto.method=cronJob: the default ("helm") generates new
  #   certificates on every render, which would show a diff on every plan.
  values = [yamlencode({
    ipam                 = { mode = "kubernetes" }
    kubeProxyReplacement = true
    k8sServiceHost       = "localhost"
    k8sServicePort       = 7445
    cgroup = {
      autoMount = { enabled = false }
      hostRoot  = "/sys/fs/cgroup"
    }
    securityContext = {
      capabilities = {
        ciliumAgent      = ["CHOWN", "KILL", "NET_ADMIN", "NET_RAW", "IPC_LOCK", "SYS_ADMIN", "SYS_RESOURCE", "DAC_OVERRIDE", "FOWNER", "SETGID", "SETUID"]
        cleanCiliumState = ["NET_ADMIN", "SYS_ADMIN", "SYS_RESOURCE"]
      }
    }
    operator = { replicas = var.operator_replicas }
    hubble   = { tls = { auto = { method = "cronJob" } } }
  })]
}
