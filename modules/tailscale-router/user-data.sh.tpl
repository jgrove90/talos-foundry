#!/bin/bash
# Tailscale subnet router bootstrap (Amazon Linux 2023). Runs once, on first boot.
set -euo pipefail
exec > >(tee /var/log/tailscale-router-bootstrap.log | logger -t tailscale-bootstrap) 2>&1

# Retry: the NAT instance may still be coming up.
retry() { for i in $(seq 1 30); do "$@" && return 0; sleep 10; done; return 1; }

retry curl -fsSL -o /etc/yum.repos.d/tailscale.repo \
  https://pkgs.tailscale.com/stable/amazon-linux/2023/tailscale.repo
retry dnf install -y tailscale

cat >/etc/sysctl.d/99-tailscale.conf <<'SYSCTL'
net.ipv4.ip_forward = 1
net.ipv6.conf.all.forwarding = 1
SYSCTL
sysctl --system

systemctl enable --now tailscaled

retry tailscale up \
  --authkey='${auth_key}' \
  --hostname='${hostname}' \
  --advertise-routes='${advertise_routes}' \
  --advertise-tags='${tag}'
