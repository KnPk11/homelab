#!/usr/bin/env bash
# =============================================================================
# deploy-app.sh
#
# Decrypt Gitea environment file and provision /srv/gitea/.
#
# Usage:
#   sudo ./deploy-app.sh
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(dirname "$(readlink -f "$0")")"
TARGET_DIR="/srv/gitea"
ENV_FILE="$SCRIPT_DIR/.env"

if [[ $EUID -ne 0 ]]; then
    exec sudo "$0" "$@"
fi

umask 077
mkdir -p "$TARGET_DIR"
tmp=$(mktemp "$TARGET_DIR/.gitea-env.XXXXXXXX")
trap 'rm -f "$tmp"' EXIT
sops -d "$ENV_FILE" > "$tmp"
test -s "$tmp"
mv -T "$tmp" "$TARGET_DIR/.env"
