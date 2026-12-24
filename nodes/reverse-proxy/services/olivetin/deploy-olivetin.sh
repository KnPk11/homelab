#!/usr/bin/env bash
# =============================================================================
# deploy-olivetin.sh
#
# Install/update OliveTin bare-metal on reverse-proxy as an unprivileged
# system user (`olivetin`), render config.yaml with local auth credentials from
# /srv/olivetin/olivetin.env, deploy least-privilege sudoers and unban scripts,
# validate config syntax, and restart OliveTin.service.
#
# Usage:
#   sudo ./deploy-olivetin.sh
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(dirname "$(readlink -f "$0")")"
OLIVETIN_VERSION="${OLIVETIN_VERSION:-3000.24.3}"
ENV_FILE="/srv/olivetin/olivetin.env"
SOPS_ENV_FILE="$SCRIPT_DIR/olivetin.env"

if [[ $EUID -ne 0 ]]; then
    echo "Error: run as root (use sudo)." >&2
    exit 1
fi

# Auto-decrypt SOPS-encrypted olivetin.env on fresh rebuilds if runtime file is absent
if [[ ! -f "$ENV_FILE" ]]; then
    if [[ -f "$SOPS_ENV_FILE" ]] && command -v sops >/dev/null 2>&1; then
        echo "Decrypting $SOPS_ENV_FILE -> $ENV_FILE via SOPS..."
        mkdir -p /srv/olivetin
        umask 077
        sops -d "$SOPS_ENV_FILE" > "$ENV_FILE"
        chmod 600 "$ENV_FILE"
        chown root:root "$ENV_FILE"
    else
        echo "Error: $ENV_FILE does not exist." >&2
        echo "Decrypt $SOPS_ENV_FILE with sops or run the interactive password setup script:" >&2
        echo "  sudo $SCRIPT_DIR/set-olivetin-password.sh" >&2
        exit 1
    fi
fi

# 1. Parse secrets safely without shell expansion (handles both quoted and unquoted $argon2id$ hashes)
OLIVETIN_ADMIN_USER=""
OLIVETIN_ADMIN_PASSWORD_HASH=""
while IFS= read -r line || [[ -n "$line" ]]; do
    [[ -z "$line" || "$line" =~ ^[[:space:]]*# ]] && continue
    key="${line%%=*}"
    val="${line#*=}"
    if [[ "$val" =~ ^\'(.*)\'$ ]]; then
        val="${BASH_REMATCH[1]}"
    elif [[ "$val" =~ ^\"(.*)\"$ ]]; then
        val="${BASH_REMATCH[1]}"
    fi
    case "$key" in
        OLIVETIN_ADMIN_USER) OLIVETIN_ADMIN_USER="$val" ;;
        OLIVETIN_ADMIN_PASSWORD_HASH) OLIVETIN_ADMIN_PASSWORD_HASH="$val" ;;
    esac
done < "$ENV_FILE"

if [[ -z "$OLIVETIN_ADMIN_USER" || -z "$OLIVETIN_ADMIN_PASSWORD_HASH" ]]; then
    echo "Error: OLIVETIN_ADMIN_USER and OLIVETIN_ADMIN_PASSWORD_HASH must be set in $ENV_FILE." >&2
    exit 1
fi
if [[ "$OLIVETIN_ADMIN_PASSWORD_HASH" != \$argon2id\$* ]]; then
    echo "Error: OLIVETIN_ADMIN_PASSWORD_HASH does not look like an Argon2id hash." >&2
    exit 1
fi

export OLIVETIN_ADMIN_USER OLIVETIN_ADMIN_PASSWORD_HASH

# 2. Install OliveTin .deb if binary is missing
if [[ ! -x /usr/local/bin/OliveTin ]]; then
    echo "Installing OliveTin ${OLIVETIN_VERSION}..."
    TMP_DEB="$(mktemp /tmp/OliveTin_XXXXXX.deb)"
    trap 'rm -f "$TMP_DEB"' EXIT
    curl -fSL -o "$TMP_DEB" \
        "https://github.com/OliveTin/OliveTin/releases/download/${OLIVETIN_VERSION}/OliveTin_linux_amd64.deb"
    dpkg -i "$TMP_DEB"
fi

# 3. Create dedicated unprivileged system user if absent
if ! id -u olivetin >/dev/null 2>&1; then
    useradd --system --no-create-home --shell /usr/sbin/nologin olivetin
fi

# 4. Install root-owned unban & list scripts (not writable by olivetin)
install -o root -g root -m 0755 "$SCRIPT_DIR/unban-ip.sh" /usr/local/bin/unban-ip.sh
install -o root -g root -m 0755 "$SCRIPT_DIR/list-banned.sh" /usr/local/bin/list-banned.sh

# 5. Install and validate least-privilege sudoers drop-in
install -o root -g root -m 0440 "$SCRIPT_DIR/sudoers-olivetin" /etc/sudoers.d/olivetin-unban
visudo -cf /etc/sudoers.d/olivetin-unban

# 6. Render OliveTin config (owned by root, readable only by root + olivetin)
mkdir -p /etc/OliveTin /etc/OliveTin/custom-webui /var/lib/olivetin /srv/olivetin
TMP_CFG="$(mktemp /etc/OliveTin/config.yaml.XXXXXX)"
trap 'rm -f "$TMP_CFG"' EXIT
envsubst '${OLIVETIN_ADMIN_USER} ${OLIVETIN_ADMIN_PASSWORD_HASH}' < "$SCRIPT_DIR/config.yaml" > "$TMP_CFG"
chown root:olivetin "$TMP_CFG"
chmod 0640 "$TMP_CFG"
mv "$TMP_CFG" /etc/OliveTin/config.yaml

# Allow OliveTin to persist sessions without making /etc/OliveTin writable
touch /etc/OliveTin/sessions.yaml
chown olivetin:olivetin /etc/OliveTin/sessions.yaml
chmod 0600 /etc/OliveTin/sessions.yaml

chown olivetin:olivetin /var/lib/olivetin
chmod 0750 /var/lib/olivetin

# 7. Harden systemd unit via drop-in so OliveTin never runs as root
mkdir -p /etc/systemd/system/OliveTin.service.d
cat <<'EOF' > /etc/systemd/system/OliveTin.service.d/override.conf
[Service]
User=olivetin
Group=olivetin
WorkingDirectory=/var/lib/olivetin
ExecStart=
ExecStart=/usr/local/bin/OliveTin -configdir /etc/OliveTin
EOF

# 8. Validate config before restarting
su -s /bin/sh olivetin -c '/usr/local/bin/OliveTin -configdir /etc/OliveTin -syntaxcheck'

systemctl daemon-reload
systemctl enable --now OliveTin.service
systemctl restart OliveTin.service

echo "OliveTin deployment complete (local authentication enabled for '${OLIVETIN_ADMIN_USER}')."
