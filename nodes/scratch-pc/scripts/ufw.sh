#!/usr/bin/env bash
# =============================================================================
# UFW Firewall Setup Script ? Scratch PC
#
# Apply the tracked rules without resetting UFW or discarding local rules.
# Usage:
#   sudo ./ufw.sh
# =============================================================================
set -euo pipefail

HOMELAB_LAN_SUBNET="192.168.50.0/24"
MAIN_LAN_SUBNET="192.168.1.0/24"
MIKROTIK_LAN_SUBNET="192.168.88.0/24"
CADDY_IP="192.168.50.101"
WEB_BACKEND_PORTS="3923,8088,8096,8585,10482,10742,10750,33363"
K3S_PEERS=("192.168.50.96" "192.168.50.91")
K3S_POD_CIDR="10.42.0.0/16"

if [[ $EUID -ne 0 ]]; then
    exec sudo "$0" "$@"
fi

ufw_status=$(LC_ALL=C ufw status)
case "${ufw_status%%$'\n'*}" in
    'Status: active')
        enable_firewall=false
        ;;
    'Status: inactive')
        enable_firewall=true
        ufw default deny incoming
        ufw default allow outgoing
        ufw default deny routed
        ;;
    *)
        printf '%s\n' 'Unable to determine UFW status.' >&2
        exit 1
        ;;
esac

ufw allow from "$HOMELAB_LAN_SUBNET" comment 'Full Access (Homelab LAN)'
ufw allow from "$MAIN_LAN_SUBNET" comment 'Full Access (Main LAN)'
ufw allow from "$MIKROTIK_LAN_SUBNET" comment 'Full Access (MikroTik LAN)'
ufw route allow from "$K3S_POD_CIDR" to "$K3S_POD_CIDR" comment 'k3s pod network'

# Place IPv4 peer allows ahead of existing broad LAN rules.
for peer in "${K3S_PEERS[@]}"; do
    ufw prepend allow in proto udp from "$peer" to any port 8472 comment 'K3s Flannel peer'
    ufw prepend allow in proto tcp from "$peer" to any port 10250 comment 'K3s kubelet peer'
done
# UFW skips an insert with the same selector as a legacy unrestricted allow.
# Install the peer exceptions first, then remove only the superseded allows.
ufw --force delete allow 8472/udp
ufw --force delete allow 10250/tcp
ufw --force delete allow 6443/tcp
ufw --force delete allow from "$HOMELAB_LAN_SUBNET" to any port 8472 proto udp
ufw --force delete allow from "$HOMELAB_LAN_SUBNET" to any port 10250 proto tcp
ufw --force delete allow from "$HOMELAB_LAN_SUBNET" to any port 30363 proto tcp

k3s_deny_position=$((2 * ${#K3S_PEERS[@]} + 1))
ufw insert "$k3s_deny_position" deny in proto udp from 0.0.0.0/0 to any port 8472 comment 'Restrict Flannel to K3s peers'
ufw insert "$((k3s_deny_position + 1))" deny in proto tcp from 0.0.0.0/0 to any port 10250 comment 'Restrict kubelet to K3s peers'
ufw insert "$((k3s_deny_position + 2))" deny in proto tcp from 0.0.0.0/0 to any port 6443 comment 'K3s API runs on k8s'
ufw prepend deny in proto udp from ::/0 to any port 8472 comment 'Restrict Flannel to K3s peers'
ufw prepend deny in proto tcp from ::/0 to any port 6443,10250 comment 'K3s peers use IPv4'

# Allow Caddy before blocking direct IPv4 and IPv6 access to the backends.
ufw prepend allow in proto tcp from "$CADDY_IP" to any port "$WEB_BACKEND_PORTS" comment 'Web backends via Caddy only'
ufw insert 2 deny in proto tcp from 0.0.0.0/0 to any port "$WEB_BACKEND_PORTS" comment 'Block direct web backend access'
ufw prepend deny in proto tcp from ::/0 to any port "$WEB_BACKEND_PORTS" comment 'Block direct web backend access'

if "$enable_firewall"; then
    ufw --force enable
fi
ufw status verbose
