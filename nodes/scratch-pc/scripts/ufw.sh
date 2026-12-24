#!/usr/bin/env bash
# =============================================================================
# UFW Firewall Setup Script – Scratch PC
#
# UFW setup for scratch-pc (.85): trusted LANs, Docker, and k3s cluster access.
#
# Usage:
#   sudo ./ufw.sh
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(dirname "$(readlink -f "$0")")"

MAIN_LAN_SUBNET="192.168.88.0/24"
HOMELAB_LAN_SUBNET="192.168.50.0/24"
CADDY_IP="192.168.50.101"
WEB_BACKEND_PORTS="3923,8088,8096,8585,10482,10742,10750,33363"
DOCKER_SUBNET="172.16.0.0/12"
K3S_PEERS=("192.168.50.96" "192.168.50.91")

if [[ $EUID -ne 0 ]]; then
    exec sudo "$0" "$@"
fi

echo "--- Starting Firewall Configuration for .85 (scratch-pc) ---"

# 1. Reset and Default Deny Policies
ufw --force reset
ufw default deny incoming
ufw default allow outgoing
ufw default deny routed

# 2. Web Backends (before broad subnet allows)
ufw allow in proto tcp from "$CADDY_IP" to any port "$WEB_BACKEND_PORTS" comment 'Web backends via Caddy only'
ufw deny in proto tcp to any port "$WEB_BACKEND_PORTS" comment 'Block direct web backend access'

# 3. K3s worker access (before broad subnet allows)
for peer in "${K3S_PEERS[@]}"; do
    ufw allow in proto udp from "$peer" to any port 8472 comment 'K3s Flannel peer'
    ufw allow in proto tcp from "$peer" to any port 10250 comment 'K3s kubelet peer'
done
ufw deny in proto udp to any port 8472 comment 'Restrict Flannel to K3s peers'
ufw deny in proto tcp to any port 10250 comment 'Restrict kubelet to K3s peers'
ufw deny in proto tcp to any port 6443 comment 'K3s API runs on k8s'

# 4. Trusted Internal Subnets
ufw allow from "$HOMELAB_LAN_SUBNET" comment 'Full Access (Homelab LAN)'
ufw allow from "$MAIN_LAN_SUBNET" comment 'Full Access (Main LAN)'
ufw allow from "$DOCKER_SUBNET" comment 'Full Access (Docker Internal)'

# 5. Enable UFW
ufw --force enable
ufw status verbose

echo "--- Firewall configuration complete! ---"
