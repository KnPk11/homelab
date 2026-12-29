#!/bin/bash
# =============================================================================
# deploy-app.sh
#
# Render dbt profiles.yml via envsubst; secrets live under /srv/dbt/.
#
# Usage:
#   sudo ./deploy-app.sh
# =============================================================================
SCRIPT_DIR="$(dirname "$(readlink -f "$0")")"
ENV_FILE="/srv/dbt/.env"
DEST_DIR="/srv/dbt"
set -euo pipefail
umask 077
[[ $EUID == 0 && $(hostname -s) == docker-data ]]

if [ ! -f "$ENV_FILE" ]; then
    echo "Error: $ENV_FILE not found. Copy .env.example there and configure it:"
    echo "  sudo mkdir -p $DEST_DIR"
    echo "  sudo cp $SCRIPT_DIR/.env.example $DEST_DIR/.env"
    echo "  sudo chmod 600 $DEST_DIR/.env"
    exit 1
fi

set -a
# shellcheck source=/dev/null
source "$ENV_FILE"
set +a

: "${GCP_PROJECT_ID:?}" "${POSTGRES_PASSWORD:?}"
install -d -m 700 "$DEST_DIR/rendered"
echo "Rendering the dbt profile outside the Git checkout..."
tmp=$(mktemp "$DEST_DIR/rendered/.profiles.XXXXXX")
trap 'rm -f "$tmp"' EXIT
envsubst < "$SCRIPT_DIR/profiles.yml" > "$tmp"
mv -T "$tmp" "$DEST_DIR/rendered/profiles.yml"

# Expect secrets already on the host under /srv/dbt/.secrets/ (not in the clone):
#   postgres_password.secret, gcp-creds.json
if [ ! -f "$DEST_DIR/.secrets/postgres_password.secret" ]; then
    echo "Warning: $DEST_DIR/.secrets/postgres_password.secret missing"
fi
if [ ! -f "$DEST_DIR/.secrets/gcp-creds.json" ]; then
    echo "Warning: $DEST_DIR/.secrets/gcp-creds.json missing"
fi

echo "Deployment complete."
