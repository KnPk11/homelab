#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")"
test -s /srv/homelab-watch/telegram.env
python3 test_disk_watch.py
install -D -m 0644 disk-watch.py /usr/local/lib/homelab/disk-watch.py
install -m 644 disk-watch.{service,timer} /etc/systemd/system/
systemctl daemon-reload
if [[ -f /etc/systemd/system/docker-critical-disk.timer ]]; then
    systemctl disable --now docker-critical-disk.timer
    systemctl stop docker-critical-disk.service
    if [[ -f /var/lib/docker-critical-disk/state.json && ! -e /var/lib/disk-watch/root.json ]]; then
        install -d -m 0700 /var/lib/private/disk-watch
        install -m 0600 /var/lib/docker-critical-disk/state.json /var/lib/private/disk-watch/root.json
    fi
fi
systemctl start disk-watch.service
systemctl enable --now disk-watch.timer
systemctl is-active disk-watch.timer
