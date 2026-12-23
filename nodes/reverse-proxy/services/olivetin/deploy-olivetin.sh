#!/usr/bin/env bash
# =============================================================================
# deploy-olivetin.sh
#
# Install/update OliveTin bare-metal on reverse-proxy as an unprivileged
# system user (`olivetin`), deploy least-privilege sudoers and unban scripts,
# link tracked config.yaml, and restart OliveTin.service.
#
# Usage:
#   sudo ./deploy-olivetin.sh
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(dirname "$(readlink -f "$0")")"
OLIVETIN_VERSION="${OLIVETIN_VERSION:-3000.24.3}"

# 1. Install OliveTin .deb if binary is missing
if [[ ! -x /usr/local/bin/OliveTin ]]; then
    echo "Installing OliveTin ${OLIVETIN_VERSION}..."
    TMP_DEB="$(mktemp /tmp/OliveTin_XXXXXX.deb)"
    trap 'rm -f "$TMP_DEB"' EXIT
    curl -fSL -o "$TMP_DEB" \
        "https://github.com/OliveTin/OliveTin/releases/download/${OLIVETIN_VERSION}/OliveTin_linux_amd64.deb"
    dpkg -i "$TMP_DEB"
fi

# 2. Create dedicated unprivileged system user if absent
if ! id -u olivetin >/dev/null 2>&1; then
    useradd --system --no-create-home --shell /usr/sbin/nologin olivetin
fi

# 3. Install root-owned unban & list scripts (copied, not writable by olivetin)
install -o root -g root -m 0755 "$SCRIPT_DIR/unban-ip.sh" /usr/local/bin/unban-ip.sh
install -o root -g root -m 0755 "$SCRIPT_DIR/list-banned.sh" /usr/local/bin/list-banned.sh

# 4. Install and validate least-privilege sudoers drop-in
install -o root -g root -m 0440 "$SCRIPT_DIR/sudoers-olivetin" /etc/sudoers.d/olivetin-unban
visudo -cf /etc/sudoers.d/olivetin-unban

# 5. Deploy OliveTin config (owned by root, readable by olivetin)
mkdir -p /etc/OliveTin /var/lib/olivetin
install -o root -g olivetin -m 0640 "$SCRIPT_DIR/config.yaml" /etc/OliveTin/config.yaml
chown olivetin:olivetin /var/lib/olivetin
chmod 0750 /var/lib/olivetin

# 6. Harden systemd unit via drop-in so OliveTin never runs as root
mkdir -p /etc/systemd/system/OliveTin.service.d
cat <<'EOF' > /etc/systemd/system/OliveTin.service.d/override.conf
[Service]
User=olivetin
Group=olivetin
WorkingDirectory=/var/lib/olivetin
EOF

# 7. Validate config before restarting
su -s /bin/sh olivetin -c '/usr/local/bin/OliveTin -config /etc/OliveTin/config.yaml -checkConfig' || \
    /usr/local/bin/OliveTin -config /etc/OliveTin/config.yaml -checkConfig

systemctl daemon-reload
systemctl enable --now OliveTin.service
systemctl restart OliveTin.service

echo "OliveTin deployment complete."
