#!/usr/bin/env bash
# =============================================================================
# install.sh
# Description: Install Gitea backup script, systemd service, and timer
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(dirname "$(readlink -f "$0")")"

if [[ $EUID -ne 0 ]]; then
    exec sudo "$0" "$@"
fi

install -m 0644 "$SCRIPT_DIR/mnt-gitea.mount" /etc/systemd/system/
echo "[+] Installing Gitea backup script to /usr/local/bin..."
cp "$SCRIPT_DIR/gitea-backup.sh" /usr/local/bin/gitea-backup.sh
chmod 755 /usr/local/bin/gitea-backup.sh

echo "[+] Installing systemd service and timer units..."
install -m 0644 "$SCRIPT_DIR"/{gitea-backup.service,gitea-backup-alert.service,gitea-backup.timer} /etc/systemd/system/

echo "[+] Reloading systemd and enabling timer..."
systemctl daemon-reload
systemctl enable --now gitea-backup.timer

echo "[+] Gitea backup installation complete."
systemctl status gitea-backup.timer --no-pager
