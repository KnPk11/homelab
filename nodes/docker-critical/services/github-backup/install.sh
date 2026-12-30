#!/usr/bin/env bash
# =============================================================================
# install.sh
# Description: Install GitHub backup script, configuration, service, and timer
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(dirname "$(readlink -f "$0")")"

if [[ $EUID -ne 0 ]]; then
    exec sudo "$0" "$@"
fi

[[ $(hostname -s) == docker-critical ]]
install -d -m 0700 /srv/github-backup
test -s /srv/github-backup/.env
chmod 0600 /srv/github-backup/.env
install -m 0644 "$SCRIPT_DIR/conf.yml" /srv/github-backup/conf.yml
install -m 0755 "$SCRIPT_DIR/github-backup.sh" /usr/local/bin/
install -m 0644 "$SCRIPT_DIR"/{mnt-github.mount,github-backup.service,github-backup-alert.service,github-backup.timer} /etc/systemd/system/
systemctl daemon-reload
echo "Test github-backup.service before enabling github-backup.timer."
