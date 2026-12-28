#!/usr/bin/env bash
# Stage validated defaults without restarting Docker or recreating containers.
set -euo pipefail
[[ $EUID == 0 ]]
install -d /etc/docker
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
