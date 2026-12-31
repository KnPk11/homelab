#!/usr/bin/env bash
# =============================================================================
# UFW Firewall Setup Script — Scratch PC
#
# Declarative UFW setup for scratch-pc (.85): Caddy-only web backends,
# scoped dormant K3s worker ports, and trusted LAN/VPN/Tailscale access.
# Usage:
#   sudo ./ufw.sh
# =============================================================================
set -euo pipefail

# ── Network Topology ─────────────────────────────────────────────
# Canonical IP reference: inventory.yml
HOMELAB_LAN="192.168.50.0/24"
MAIN_LAN="192.168.88.0/24"
VPN_NETS="10.5.0.0/24 10.6.0.0/24 10.8.0.0/24 100.64.0.0/10"
CADDY_IP="192.168.50.101"
WEB_BACKEND_PORTS="3923,8088,8096,8585,10482,10742,10750,33363"
K3S_PEERS=("192.168.50.96" "192.168.50.91")
K3S_POD_CIDR="10.42.0.0/16"

if [[ $EUID -ne 0 ]]; then
    exec sudo "$0" "$@"
fi

# 1. Reset & default deny
ufw --force reset
ufw default deny incoming
ufw default allow outgoing
ufw default deny routed

# 2. Web backends — Caddy only (must precede broad LAN/VPN allows)
ufw allow in proto tcp from 192.168.50.95 to 192.168.50.85 port 2049 comment 'Copyparty scanner'
ufw deny in proto tcp to any port 2049 comment 'Restrict NFS to scanner'

ufw allow in proto tcp from "$CADDY_IP" to any port "$WEB_BACKEND_PORTS" comment 'Web backends via Caddy only'
ufw deny in proto tcp to any port "$WEB_BACKEND_PORTS" comment 'Block direct web backend access'

# 3. Dormant K3s worker — cluster peers only (must precede broad LAN/VPN allows)
for peer in "${K3S_PEERS[@]}"; do
    ufw allow in proto udp from "$peer" to any port 8472 comment 'K3s Flannel peer'
    ufw allow in proto tcp from "$peer" to any port 10250 comment 'K3s kubelet peer'
done
ufw deny in proto udp to any port 8472 comment 'Restrict Flannel to K3s peers'
ufw deny in proto tcp to any port 10250 comment 'Restrict kubelet to K3s peers'
ufw deny in proto tcp to any port 6443 comment 'K3s API runs on k8s'

# 4. Trusted LAN, VPN & Tailscale access (SSH + management)
ufw allow from "$HOMELAB_LAN" comment 'Full Access (Homelab LAN)'
ufw allow from "$MAIN_LAN" comment 'Full Access (Main LAN)'
ufw allow in on tailscale0 comment 'Full Access (Tailscale Mesh)'
for subnet in $VPN_NETS; do
    ufw allow from "$subnet" comment 'Full Access (VPN)'
done
ufw route allow from "$K3S_POD_CIDR" to "$K3S_POD_CIDR" comment 'k3s pod network'

# 5. Enable
ufw --force enable
ufw status numbered
