terraform {
  required_providers {
    talos = {
      source = "siderolabs/talos"
    }
    local = {
      source = "hashicorp/local"
    }
  }
}

resource "talos_machine_secrets" "this" {
  talos_version = var.talos_version
}

# Gate: config apply only starts once the subnet route is live. A resource
# (not module-level depends_on) keeps the data sources above readable at plan.
resource "terraform_data" "network_ready" {
  input = var.network_ready
}

resource "talos_machine_configuration_apply" "controlplane_bootstrap" {
  client_configuration        = talos_machine_secrets.this.client_configuration
  machine_configuration_input = data.talos_machine_configuration.controlplane.machine_configuration
  node                        = local.bootstrap_node
  endpoint                    = local.bootstrap_node

  depends_on = [terraform_data.network_ready]
}

resource "talos_machine_bootstrap" "this" {
  node                 = local.bootstrap_node
  endpoint             = local.bootstrap_node
  client_configuration = talos_machine_secrets.this.client_configuration

  depends_on = [talos_machine_configuration_apply.controlplane_bootstrap]
}

resource "talos_machine_configuration_apply" "controlplane_followers" {
  count = length(local.follower_nodes)

  client_configuration        = talos_machine_secrets.this.client_configuration
  machine_configuration_input = data.talos_machine_configuration.controlplane.machine_configuration
  node                        = local.follower_nodes[count.index]
  endpoint                    = local.follower_nodes[count.index]

  depends_on = [talos_machine_bootstrap.this]
}

resource "talos_cluster_kubeconfig" "this" {
  node                 = local.bootstrap_node
  endpoint             = local.bootstrap_node
  client_configuration = talos_machine_secrets.this.client_configuration

  depends_on = [talos_machine_configuration_apply.controlplane_followers]
}

resource "local_sensitive_file" "talosconfig" {
  content         = data.talos_client_configuration.this.talos_config
  filename        = "${var.config_output_dir}/talosconfig"
  file_permission = "0600"
}

resource "local_sensitive_file" "kubeconfig" {
  content         = talos_cluster_kubeconfig.this.kubeconfig_raw
  filename        = "${var.config_output_dir}/kubeconfig"
  file_permission = "0600"
}