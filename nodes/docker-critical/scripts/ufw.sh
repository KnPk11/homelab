#!/usr/bin/env bash
# Run as root on the dedicated single-NIC guest, with a rollback timer armed.
set -euo pipefail
[[ $(hostname -s) == docker-critical && $EUID == 0 ]]
ip -4 -o addr show dev eth0 | grep -q ' inet 192\.168\.50\.83/'
cd "$(dirname "$(readlink -f "$0")")"
nft -c -f docker-ingress.nft
install -d /etc/docker /etc/systemd/system/docker.service.d
install -m 0644 docker-ingress.nft /etc/docker/ingress.nft
install -m 0644 ingress.conf /etc/systemd/system/docker.service.d/ingress.conf
systemctl daemon-reload
nft -f /etc/docker/ingress.nft

# Preserve existing rules on repeat runs. Review and retire obsolete allows explicitly.
ufw default deny incoming
ufw default allow outgoing
ufw default deny routed
for source in 192.168.88.0/24 10.5.0.0/24 192.168.50.105 192.168.50.115 192.168.50.87; do
    ufw allow in on eth0 proto tcp from "$source" to any port 22 comment 'SSH administration'
    ufw allow in on eth0 proto tcp from "$source" to any port 2222 comment 'Gitea SSH'
done
ufw allow in on eth0 proto tcp from 192.168.50.101 to any port 3000 comment 'Gitea via Caddy'
ufw allow in on eth0 proto tcp from 192.168.50.101 to any port 9103 comment 'Vaultwarden via Caddy'
ufw allow in on eth0 proto tcp from 192.168.50.95 to any port 9001 comment 'Portainer Server'
ufw allow in on eth0 proto tcp from 192.168.50.95 to any port 2375 comment 'WUD Socket Proxy (read-only)'
ufw allow in on eth0 proto tcp to any port 1001:1006 comment 'Anytype TCP'
ufw allow in on eth0 proto udp to any port 1011:1016 comment 'Anytype UDP'
ufw --force enable
ufw status verbose
