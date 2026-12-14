# Karpenter on the control plane (ADR 011 phase 2). Rendered locally and
# installed as Talos inline manifests, like Cilium and the CCM. Changes reach
# a running cluster through `talosctl upgrade-k8s`.
data "helm_template" "karpenter" {
  name         = "karpenter"
  namespace    = "kube-system"
  repository   = "oci://public.ecr.aws/karpenter"
  chart        = "karpenter"
  version      = local.chart_version
  kube_version = var.kubernetes_version
  include_crds = true

  # Chart defaults kept: priorityClassName system-cluster-critical, required
  # anti-affinity on hostname and on karpenter.sh/nodepool (never runs on a
  # node it manages).
  # - Control plane only: toleration + nodeSelector.
  # - hostNetwork: IMDS hop limit is 1, so only host-network pods get the
  #   control plane role's credentials. dnsPolicy Default resolves AWS
  #   endpoints through the VPC resolver without CoreDNS.
  # - eksControlPlane=false + clusterEndpoint: no EKS API calls.
  values = [yamlencode({
    replicas    = var.replicas
    hostNetwork = true
    dnsPolicy   = "Default"
    nodeSelector = {
      "kubernetes.io/os"                      = "linux"
      "node-role.kubernetes.io/control-plane" = ""
    }
    tolerations = [
      { key = "node-role.kubernetes.io/control-plane", operator = "Exists", effect = "NoSchedule" },
      { key = "CriticalAddonsOnly", operator = "Exists" },
    ]
    controller = {
      resources = {
        requests = { cpu = "200m", memory = "512Mi" }
        limits   = { memory = "1Gi" }
      }
    }
    settings = {
      clusterName       = var.cluster_name
      clusterEndpoint   = var.cluster_endpoint
      eksControlPlane   = false
      interruptionQueue = aws_sqs_queue.interruption.name
    }
  })]
}

locals {
  # Custom AMI family: Karpenter passes userData through unchanged and adds no
  # block device. Talos boots from the worker config in user data.
  ec2_node_class = {
    apiVersion = "karpenter.k8s.aws/v1"
    kind       = "EC2NodeClass"
    metadata   = { name = local.node_class_name }
    spec = {
      amiFamily        = "Custom"
      amiSelectorTerms = [{ id = var.ami_id }]
      instanceProfile  = aws_iam_instance_profile.worker.name
      subnetSelectorTerms = [
        { tags = { "karpenter.sh/discovery" = var.cluster_name } },
      ]
      securityGroupSelectorTerms = [
        { tags = { "karpenter.sh/discovery" = var.cluster_name } },
      ]
      metadataOptions = {
        httpEndpoint            = "enabled"
        httpProtocolIPv6        = "disabled"
        httpPutResponseHopLimit = 1
        httpTokens              = "required"
      }
      blockDeviceMappings = [{
        deviceName = var.root_device_name
        ebs = {
          volumeSize          = "20Gi"
          volumeType          = "gp3"
          encrypted           = true
          deleteOnTermination = true
        }
      }]
      userData = var.worker_user_data
      # Custom AMI family: Karpenter cannot read the kubelet config in user
      # data, so values that differ from its EKS-style defaults are declared
      # here. Talos keeps the kubelet default of 110 pods; without this,
      # Karpenter assumes the ENI-based limit (e.g. 17 on a t3a.medium) and
      # launches more nodes than needed.
      kubelet = { maxPods = 110 }
      tags    = local.node_tags
    }
  }

  node_pool = {
    apiVersion = "karpenter.sh/v1"
    kind       = "NodePool"
    metadata   = { name = "default" }
    spec = {
      template = {
        spec = {
          nodeClassRef = {
            group = "karpenter.k8s.aws"
            kind  = "EC2NodeClass"
            name  = local.node_class_name
          }
          # amd64: the Talos AMI lookup is amd64. On-demand only (ADR 011).
          requirements = [
            { key = "kubernetes.io/arch", operator = "In", values = ["amd64"] },
            { key = "kubernetes.io/os", operator = "In", values = ["linux"] },
            { key = "karpenter.sh/capacity-type", operator = "In", values = ["on-demand"] },
            { key = "karpenter.k8s.aws/instance-category", operator = "In", values = ["c", "m", "t"] },
            { key = "karpenter.k8s.aws/instance-generation", operator = "Gt", values = ["2"] },
            # At least 2 GiB, Talos's recommended minimum for workers. Without
            # it Karpenter picks e.g. a t3a.nano (0.5 GiB) for a tiny pod, and
            # Talos cannot boot far enough to join (seen on the first deploy).
            { key = "karpenter.k8s.aws/instance-memory", operator = "Gt", values = ["2047"] },
          ]
          # Replace nodes after 30 days so they pick up AMI/config changes.
          expireAfter = "720h"
        }
      }
      limits = { cpu = tostring(var.cpu_limit) }
      disruption = {
        consolidationPolicy = "WhenEmptyOrUnderutilized"
        consolidateAfter    = "1m"
      }
    }
  }
}
