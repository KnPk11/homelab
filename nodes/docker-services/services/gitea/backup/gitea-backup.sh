#!/usr/bin/env bash
set -euo pipefail
umask 077
KEEP_ARCHIVES="${KEEP_ARCHIVES:-7}"
if [[ ! "$KEEP_ARCHIVES" =~ ^[1-9][0-9]*$ ]]; then
    echo "KEEP_ARCHIVES must be a positive integer" >&2
    exit 1
fi

BACKUP_ROOT="/mnt/nas/Apps/gitea_backups"
TIMESTAMP=$(date +%Y%m%d_%H%M%S)
LOG_TAG="gitea-backup"
CONTAINER_NAME="gitea"
# Master Admin public recipient from the fallback rule in .sops.yaml
readonly RECIPIENT="age1kr7vgr0zfnfkxrll08vdnheezfyd8nxdsv8suays42q5jfwedc9qn6c895"
DEST_FILE="$BACKUP_ROOT/gitea_dump_${TIMESTAMP}.zip.age"

logger -t "$LOG_TAG" "Starting Gitea backup to $BACKUP_ROOT..."
echo "[$(date -u +'%Y-%m-%d %H:%M:%SZ')] Starting Gitea backup to $BACKUP_ROOT..."

# 1. Ensure NFS backup destination is mounted
if ! mountpoint -q /mnt/nas; then
    mount /mnt/nas || {
        logger -s -t "$LOG_TAG" "ERROR: /mnt/nas is not mounted and failed to mount."
        echo "ERROR: /mnt/nas is not mounted and failed to mount." >&2
        exit 1
    }
fi

mkdir -p "$BACKUP_ROOT"

# 2. Check Gitea container status
if ! docker ps --format '{{.Names}}' | grep -q "^${CONTAINER_NAME}$"; then
    logger -s -t "$LOG_TAG" "ERROR: Container '${CONTAINER_NAME}' is not running."
    echo "ERROR: Container '${CONTAINER_NAME}' is not running." >&2
    exit 1
fi

# Keep plaintext in private temporary directories on the source host.
for tool in age unzip cmp; do command -v "$tool" >/dev/null; done
DEST_TMP=""
DUMP_DIR=""
WORK_DIR=$(mktemp -d /tmp/gitea-backup.XXXXXXXX)
cleanup() {
    rm -f -- "$WORK_DIR/dump.zip" "$WORK_DIR/dump.zip.age"
    rmdir "$WORK_DIR"
    if [[ -n "$DUMP_DIR" ]]; then
        docker exec -u git "$CONTAINER_NAME" rm -f "$DUMP_DIR/dump.zip"
        docker exec -u git "$CONTAINER_NAME" rmdir "$DUMP_DIR"
    fi
    if [[ -n "$DEST_TMP" ]]; then rm -f -- "$DEST_TMP"; fi
}
trap cleanup EXIT
DUMP_DIR=$(docker exec -u git "$CONTAINER_NAME" mktemp -d /tmp/gitea-backup.XXXXXXXX)
TEMP_DUMP="$DUMP_DIR/dump.zip"
docker exec -u git -w /tmp "$CONTAINER_NAME" gitea dump \
    --work-path /data/gitea \
    --config /data/gitea/conf/app.ini \
    --file "$TEMP_DUMP"

docker cp "$CONTAINER_NAME:$TEMP_DUMP" "$WORK_DIR/dump.zip"
unzip -tq "$WORK_DIR/dump.zip" >/dev/null
age -r "$RECIPIENT" -o "$WORK_DIR/dump.zip.age" "$WORK_DIR/dump.zip"

# Publish only after verifying the staged ciphertext on OMV.
DEST_TMP=$(mktemp "$BACKUP_ROOT/.gitea-backup.XXXXXXXX")
cp "$WORK_DIR/dump.zip.age" "$DEST_TMP"
chmod 600 "$DEST_TMP"
cmp "$WORK_DIR/dump.zip.age" "$DEST_TMP"
mv -T "$DEST_TMP" "$DEST_FILE"
DEST_TMP=""

# Keep the newest completed archives by timestamp.
mapfile -t ARCHIVES < <(find "$BACKUP_ROOT" -maxdepth 1 -regextype posix-extended -type f \
    -regex '.*/gitea_dump_[0-9]{8}_[0-9]{6}\.zip(\.age)?' | LC_ALL=C sort -r)
for old_archive in "${ARCHIVES[@]:KEEP_ARCHIVES}"; do
    rm -f -- "$old_archive"
done

BACKUP_SIZE=$(ls -lh "$DEST_FILE" | awk '{print $5}')
logger -t "$LOG_TAG" "Gitea backup completed successfully. File: $DEST_FILE ($BACKUP_SIZE)"
echo "[$(date -u +'%Y-%m-%d %H:%M:%SZ')] Backup completed successfully: $DEST_FILE ($BACKUP_SIZE)"
