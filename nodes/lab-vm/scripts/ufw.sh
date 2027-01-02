#!/usr/bin/env bash
# =============================================================================
# UFW Firewall Setup Script
#
# UFW setup for lab-vm / OpenClaw (.91): Caddy-only Command Centre (:8088),
# trusted LANs, k3s worker rules, and scoped VPN SSH / Paperclip (:3100).
#
# Usage:
#   sudo ./ufw.sh
# =============================================================================
set -euo pipefail

# ── Network Topology ─────────────────────────────────────────────
# Canonical IP reference: inventory.yml
MAIN_LAN_SUBNET="192.168.88.0/24"
HOMELAB_LAN_SUBNET="192.168.50.0/24"
DOCKER_SUBNET="172.16.0.0/12"
VPN_NETS="10.5.0.0/24 10.6.0.0/24 10.8.0.0/24 100.64.0.0/10"
PAPERCLIP_VPN_NETS="10.5.0.0/24 100.64.0.0/10"
CADDY_IP="192.168.50.101"
K8S_IP="192.168.50.96"

if [[ $EUID -ne 0 ]]; then
    exec sudo "$0" "$@"
fi

echo "--- Starting Firewall Configuration for .91 (lab-vm) ---"

# 1. Reset and Default Deny
ufw --force reset
ufw default deny incoming
ufw default allow outgoing
ufw default deny routed

# 2. Command Centre (Caddy SSO) — Caddy only (must precede broad LAN allows)
ufw allow in proto tcp from "$CADDY_IP" to any port 8088 comment 'Command Centre via Caddy SSO only'
ufw deny in proto tcp to any port 8088 comment 'Block direct Command Centre access'

# 3. Trusted Internal Zones
# We trust our own LAN subnets and Docker internals (experimental apps stay friction-free;
# Proxmox 103.fw still enforces Caddy-only ingress outside the guest)
ufw allow from "$MAIN_LAN_SUBNET" comment 'Full Access (Main LAN)'
ufw allow from "$HOMELAB_LAN_SUBNET" comment 'Full Access (Homelab LAN)'
ufw allow from "$DOCKER_SUBNET" comment 'Full Access (Docker Internal)'

# 4. k3s Worker Node Rules
ufw allow from "$K8S_IP" to any port 8472 proto udp comment 'k3s Flannel VXLAN (from k8s)'
ufw allow from "$HOMELAB_LAN_SUBNET" to any port 8472 proto udp comment 'k3s Flannel VXLAN (homelab LAN)'
ufw allow from "$K8S_IP" to any port 10250 proto tcp comment 'k3s Kubelet (from k8s)'
ufw allow from "$HOMELAB_LAN_SUBNET" to any port 10250 proto tcp comment 'k3s kubelet API'

# 5. Restricted VPN Access (SSH + Paperclip Web UI)
for subnet in $VPN_NETS; do
    ufw allow from "$subnet" to any port 22 proto tcp comment 'SSH (VPN)'
done
for subnet in $PAPERCLIP_VPN_NETS; do
    ufw allow from "$subnet" to any port 3100 proto tcp comment 'Paperclip Web UI (VPN)'
done

# 6. Enable
ufw --force enable
ufw status numbered

echo "--- Firewall configuration complete! ---"

