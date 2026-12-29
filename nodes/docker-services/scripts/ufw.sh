#!/usr/bin/env bash
# =============================================================================
# UFW + Docker Ingress Firewall Setup Script – docker-services (VM 100)
#
# Idempotent firewall setup aligned with shared/proxmox/firewall.sh (100.fw)
# and docker-ingress.nft (canonical priority -5 Docker forward hook).
# Preserves existing UFW rules on repeat runs; retire obsolete allows explicitly.
#
# Usage:
#   sudo ./ufw.sh
# =============================================================================
set -euo pipefail

# If not run as root, re-execute with sudo
if [[ $EUID -ne 0 ]]; then
    exec sudo "$0" "$@"
fi

[[ $(hostname -s) == docker-services ]]
ip -4 -o addr show dev ens18 | grep -q ' inet 192\.168\.50\.95/'

# ── Network Topology ─────────────────────────────────────────────
# Canonical IP reference: inventory.yml
MAIN_LAN="192.168.88.0/24"
HOMELAB_LAN="192.168.50.0/24"
CADDY_IP="192.168.50.101"
AITOOLS_IP="192.168.50.105"
AITOOLS_DR_IP="192.168.50.115"
VPNS_IP="192.168.50.87"
DOCKER_LAN="172.16.0.0/12"
VPN_SOURCES=("10.5.0.0/24" "$VPNS_IP")

SCRIPT_DIR="$(dirname "$(readlink -f "$0")")"
cd "$SCRIPT_DIR"

echo "--- Applying Docker nftables Ingress Policy ---"
nft -c -f docker-ingress.nft
install -d /etc/docker /etc/systemd/system/docker.service.d
install -m 0644 docker-ingress.nft /etc/docker/ingress.nft
install -m 0644 ingress.conf /etc/systemd/system/docker.service.d/10-ingress.conf
systemctl daemon-reload
nft -f /etc/docker/ingress.nft

echo "--- Applying UFW Host Input Policy (non-resetting) ---"
ufw default deny incoming
ufw default allow outgoing
ufw default deny routed

# Full trust zones (Main LAN, Caddy LXC, AI Tools, Docker internal)
ufw allow from "$MAIN_LAN" comment 'Full Access (Main LAN)'
ufw allow from "$CADDY_IP" comment 'Full Access (Caddy LXC)'
ufw allow from "$AITOOLS_IP" comment 'Full Access (AI Tools)'
ufw allow from "$AITOOLS_DR_IP" comment 'Full Access (AI Tools DR)'
ufw allow from "$DOCKER_LAN" comment 'Full Access (Docker Internal LAN)'

# Restricted VPN zones (WireGuard + Tailscale vpns SNAT, aligned with 100.fw)
for source in "${VPN_SOURCES[@]}"; do
    ufw allow in on ens18 proto tcp from "$source" to any port 22 comment 'SSH (VPN)'
    ufw allow in on ens18 proto tcp from "$source" to any port 2222 comment 'Gitea SSH (VPN)'
done

# qBittorrent Web UI (scoped to LAN, VPN, and homelab subnet — aligned with 100.fw)
for source in "$MAIN_LAN" "10.5.0.0/24" "$HOMELAB_LAN"; do
    ufw allow in on ens18 proto tcp from "$source" to any port 8091 comment 'qBittorrent Web UI'
done

# Direct published services (aligned with 100.fw & docker-ingress.nft)
ufw allow in on ens18 proto tcp to any port 1935 comment 'MediaMTX RTMP'
ufw allow in on ens18 proto tcp to any port 8554 comment 'MediaMTX RTSP'
ufw allow in on ens18 proto tcp to any port 8888 comment 'MediaMTX HLS'
ufw allow in on ens18 proto tcp to any port 3478 comment 'Nextcloud Talk STUN/TURN TCP'
ufw allow in on ens18 proto udp to any port 3478 comment 'Nextcloud Talk STUN/TURN UDP'

# IPv6 Link-Local
ufw allow from fe80::/10 comment 'IPv6 Link-Local'

ufw --force enable
ufw status verbose

echo "--- Firewall configuration complete! ---"
