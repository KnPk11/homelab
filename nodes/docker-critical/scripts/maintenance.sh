#!/usr/bin/env bash
# Install on docker-critical during initial provisioning or an empty-host window.
set -euo pipefail
[[ $EUID == 0 && $(hostname -s) == docker-critical ]]
cd "$(dirname "$(readlink -f "$0")")"
docker info >/dev/null
containers=$(docker ps -aq)
if [[ -n "$containers" ]]; then
    echo 'Containers present. Schedule a maintenance window before changing Docker defaults.' >&2
    exit 1
fi
install -d /etc/docker /etc/systemd/journald.conf.d
config=/etc/docker/daemon.json
tmp=$(mktemp /etc/docker/.logging.XXXXXX)
trap 'unlink "$tmp"' EXIT
python3 - "$config" > "$tmp" <<'PY'
import json, sys
from pathlib import Path
path = Path(sys.argv[1])
config = json.loads(path.read_text()) if path.exists() else {}
config.update({"log-driver": "local", "log-opts": {"max-size": "20m", "max-file": "3"}})
json.dump(config, sys.stdout, indent=2)
PY
dockerd --validate --config-file "$tmp"
install -m 0600 "$tmp" "$config"
printf '[Journal]\nSystemMaxUse=500M\nRuntimeMaxUse=500M\n' > /etc/systemd/journald.conf.d/90-size.conf
install -m 0644 docker-prune.service docker-prune.timer /etc/systemd/system/
systemctl daemon-reload
systemctl restart systemd-journald
systemctl restart docker
if systemctl is-enabled --quiet web-compromise-docker-events.service; then
    systemctl start web-compromise-docker-events.service
fi
systemctl enable --now docker-prune.timer fstrim.timer
docker info --format '{{.LoggingDriver}}'
