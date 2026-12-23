#!/usr/bin/env bash
# =============================================================================
# set-olivetin-password.sh
#
# Interactively set or rotate the local admin username and Argon2id password
# hash in /srv/olivetin/olivetin.env (0600), then deploy and restart OliveTin.
# Plaintext password is never printed or passed on process command lines.
#
# Usage:
#   sudo ./set-olivetin-password.sh
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(dirname "$(readlink -f "$0")")"
ENV_FILE="/srv/olivetin/olivetin.env"

if [[ $EUID -ne 0 ]]; then
    echo "Error: run as root (use sudo)." >&2
    exit 1
fi

read -rp "OliveTin admin username [k]: " ADMIN_USER
ADMIN_USER="${ADMIN_USER:-k}"

if [[ ! "$ADMIN_USER" =~ ^[a-zA-Z0-9._-]+$ ]]; then
    echo "Error: username may only contain letters, digits, ., _, -" >&2
    exit 1
fi

read -rsp "Password: " PASS1
echo ""
read -rsp "Confirm password: " PASS2
echo ""

if [[ -z "$PASS1" ]]; then
    echo "Error: password cannot be empty." >&2
    exit 1
fi
if [[ "$PASS1" != "$PASS2" ]]; then
    echo "Error: passwords do not match." >&2
    exit 1
fi

# Generate Argon2id hash without exposing plaintext in argv:
# Prefer OliveTin's local /api/PasswordHash, fall back to `argon2` CLI.
# Note: use `python3 -c` (never a heredoc) so stdin stays attached to the pipe.
HASH=""
if HASH="$(printf '%s' "$PASS1" | /usr/bin/python3 -c '
import json, sys, urllib.request
pw = sys.stdin.read()
if not pw:
    sys.exit(1)
req = urllib.request.Request(
    "http://127.0.0.1:1337/api/PasswordHash",
    data=json.dumps({"password": pw}).encode("utf-8"),
    headers={"Content-Type": "application/json"},
    method="POST",
)
with urllib.request.urlopen(req, timeout=5) as resp:
    data = json.loads(resp.read().decode("utf-8"))
    h = data.get("hash", "")
    if not h.startswith("$argon2id$"):
        sys.exit(1)
    print(h)
' 2>/dev/null)"; then
    :
elif command -v argon2 >/dev/null 2>&1; then
    SALT="$(openssl rand -hex 16)"
    HASH="$(printf '%s' "$PASS1" | argon2 "$SALT" -id -t 4 -m 16 -p 1 -e)"
else
    echo "Error: OliveTin /api/PasswordHash unreachable and 'argon2' CLI not installed." >&2
    echo "Install argon2 (apt-get install -y argon2) and re-run." >&2
    exit 1
fi

unset PASS1 PASS2

if [[ "$HASH" != \$argon2id\$* ]]; then
    echo "Error: failed to generate a valid Argon2id hash." >&2
    exit 1
fi

mkdir -p /srv/olivetin
umask 077
cat <<EOF > "$ENV_FILE"
OLIVETIN_ADMIN_USER='${ADMIN_USER}'
OLIVETIN_ADMIN_PASSWORD_HASH='${HASH}'
EOF
chmod 600 "$ENV_FILE"
chown root:root "$ENV_FILE"

echo "Saved Argon2id credentials to $ENV_FILE (0600)."
exec "$SCRIPT_DIR/deploy-olivetin.sh"
