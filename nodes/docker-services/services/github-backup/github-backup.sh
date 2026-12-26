#!/usr/bin/env bash
# =============================================================================
# github-backup.sh
# Description: Automated GitHub backup runner using Gickup (local mirror) +
#              rotating encrypted ZIP archives to OMV NFS storage
# =============================================================================
set -euo pipefail
umask 077

BACKUP_ROOT="/mnt/nas/Apps/github_backups"
MIRROR_DIR="/srv/github-backup/mirror"
CONF_FILE="/srv/github-backup/conf.yml"
ENV_FILE="/srv/github-backup/.env"
LOG_TAG="github-backup"
IMAGE_NAME="buddyspencer/gickup:ubuntu-0.10.47"
KEEP_ARCHIVES="${KEEP_ARCHIVES:-7}"
TIMESTAMP=$(date +%Y%m%d_%H%M%S)
# Master Admin public recipient from the fallback rule in .sops.yaml
readonly RECIPIENT="age1kr7vgr0zfnfkxrll08vdnheezfyd8nxdsv8suays42q5jfwedc9qn6c895"
DEST_FILE="$BACKUP_ROOT/github_backup_${TIMESTAMP}.zip.age"
DEST_TMP=""
WORK_DIR=$(mktemp -d /tmp/github-backup.XXXXXXXX)
TEMP_ZIP="$WORK_DIR/backup.zip"

cleanup() {
    rm -f -- "$TEMP_ZIP" "$TEMP_ZIP.age"
    rmdir "$WORK_DIR"
    if [[ -n "$DEST_TMP" ]]; then rm -f -- "$DEST_TMP"; fi
}
trap cleanup EXIT

if [[ ! "$KEEP_ARCHIVES" =~ ^[1-9][0-9]*$ ]]; then
    logger -s -t "$LOG_TAG" "ERROR: KEEP_ARCHIVES must be a positive integer (got '$KEEP_ARCHIVES')."
    echo "ERROR: KEEP_ARCHIVES must be a positive integer (got '$KEEP_ARCHIVES')." >&2
    exit 1
fi

logger -t "$LOG_TAG" "Starting GitHub backup to $BACKUP_ROOT (keep last $KEEP_ARCHIVES)..."
echo "[$(date -u +'%Y-%m-%d %H:%M:%SZ')] Starting GitHub backup to $BACKUP_ROOT (keep last $KEEP_ARCHIVES)..."

# 1. Ensure NFS backup destination is mounted
if ! mountpoint -q /mnt/nas; then
    mount /mnt/nas || {
        logger -s -t "$LOG_TAG" "ERROR: /mnt/nas is not mounted and failed to mount."
        echo "ERROR: /mnt/nas is not mounted and failed to mount." >&2
        exit 1
    }
fi

mkdir -p "$BACKUP_ROOT" "$MIRROR_DIR"

# 2. Check configuration, secret environment, and archive tooling
if [[ ! -f "$CONF_FILE" ]]; then
    logger -s -t "$LOG_TAG" "ERROR: Configuration file $CONF_FILE not found."
    echo "ERROR: Configuration file $CONF_FILE not found." >&2
    exit 1
fi

if [[ ! -f "$ENV_FILE" ]]; then
    logger -s -t "$LOG_TAG" "ERROR: Environment file $ENV_FILE not found."
    echo "ERROR: Environment file $ENV_FILE not found." >&2
    exit 1
fi

for tool in zip unzip age cmp; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        logger -s -t "$LOG_TAG" "ERROR: Required command '$tool' not found."
        echo "ERROR: Required command '$tool' not found." >&2
        exit 1
    fi
done

# 3. Execute Gickup one-shot container into the local incremental mirror
docker run --rm \
    --name "gickup-backup-run" \
    -v "$CONF_FILE:/gickup/conf.yml:ro" \
    -v "$MIRROR_DIR:/backups" \
    --env-file "$ENV_FILE" \
    -e TZ="Europe/London" \
    "$IMAGE_NAME" /gickup/conf.yml

if [[ ! -d "$MIRROR_DIR/github.com" ]] || [[ -z "$(ls -A "$MIRROR_DIR/github.com")" ]]; then
    logger -s -t "$LOG_TAG" "ERROR: Mirror directory $MIRROR_DIR/github.com is missing or empty after Gickup run."
    echo "ERROR: Mirror directory $MIRROR_DIR/github.com is missing or empty after Gickup run." >&2
    exit 1
fi

# 4. Package local mirror into a verified zip archive and atomically place on OMV
echo "Creating zip archive $TEMP_ZIP from $MIRROR_DIR..."
(cd "$MIRROR_DIR" && zip -rq "$TEMP_ZIP" .)
unzip -tq "$TEMP_ZIP" >/dev/null

# Only ciphertext crosses NFS. Compare the staged copy before publication.
age -r "$RECIPIENT" -o "$TEMP_ZIP.age" "$TEMP_ZIP"
rm -f -- "$TEMP_ZIP"
DEST_TMP=$(mktemp "$BACKUP_ROOT/.github-backup.XXXXXXXX")
cp "$TEMP_ZIP.age" "$DEST_TMP"
chmod 600 "$DEST_TMP"
cmp "$TEMP_ZIP.age" "$DEST_TMP"
mv -T "$DEST_TMP" "$DEST_FILE"
DEST_TMP=""

# 5. Rotate encrypted backups only. Preserve legacy ZIPs for recovery.
mapfile -t ARCHIVES < <(find "$BACKUP_ROOT" -maxdepth 1 -type f -name 'github_backup_*.zip.age' | sort -r)
if (( ${#ARCHIVES[@]} > KEEP_ARCHIVES )); then
    for old_archive in "${ARCHIVES[@]:KEEP_ARCHIVES}"; do
        echo "Removing old archive: $old_archive"
        rm -f "$old_archive"
    done
fi

BACKUP_SIZE=$(ls -lh "$DEST_FILE" | awk '{print $5}')
logger -t "$LOG_TAG" "GitHub backup completed successfully. File: $DEST_FILE ($BACKUP_SIZE)"
echo "[$(date -u +'%Y-%m-%d %H:%M:%SZ')] GitHub backup completed successfully: $DEST_FILE ($BACKUP_SIZE)"
