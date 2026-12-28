#!/usr/bin/env bash
set -euo pipefail
repo=$(realpath "$(dirname "$0")/../../../..")
src="$repo/shared/observability/homelab-audit"
dest=/usr/local/share/homelab-audit
install -d -m 755 "$dest"
install -d -m 700 /var/lib/homelab-audit
install -m 755 "$src"/{homelab-audit.py,collect.sh,notify.sh} "$dest/"
ln -sfn "$dest/homelab-audit.py" /usr/local/sbin/homelab-audit
homelab-audit status
