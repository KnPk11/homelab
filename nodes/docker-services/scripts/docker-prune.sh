#!/bin/bash
# =============================================================================
# Weekly Docker Image & Build Cache Prune (docker-services)
#
# Reclaims unused Docker images and build cache older than PRUNE_UNTIL (default
# 168h / 7 days) ahead of weekly/monthly PBS backups, then runs fstrim on
# /mnt/appdata.
#
# Safety guarantees:
#   - NEVER prunes Docker volumes (protects offline stacks' named volumes).
#   - NEVER prunes stopped containers (protects one-shot init containers).
#   - Keeps images/cache newer than PRUNE_UNTIL as a short rollback buffer.
# =============================================================================
set -euo pipefail

export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

PRUNE_UNTIL="${PRUNE_UNTIL:-168h}"
APPDATA_MOUNT="${APPDATA_MOUNT:-/mnt/appdata}"

log() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') [docker-prune] $1"
}

log "--- Starting weekly Docker prune (until=${PRUNE_UNTIL}; volumes untouched) ---"

if ! docker info >/dev/null 2>&1; then
    log "[ERROR] Docker daemon is not reachable. Aborting."
    exit 1
fi

log "Before cleanup:"
df -h "$APPDATA_MOUNT" 2>/dev/null || df -h /srv
docker system df

log "Pruning unused Docker images older than ${PRUNE_UNTIL}..."
docker image prune -af --filter "until=${PRUNE_UNTIL}"

log "Pruning unused Docker build cache older than ${PRUNE_UNTIL}..."
docker builder prune -af --filter "until=${PRUNE_UNTIL}"

if mountpoint -q "$APPDATA_MOUNT" 2>/dev/null; then
    log "Trimming freed blocks on ${APPDATA_MOUNT}..."
    fstrim -v "$APPDATA_MOUNT" || log "[WARN] fstrim returned non-zero on ${APPDATA_MOUNT}"
fi

log "After cleanup:"
df -h "$APPDATA_MOUNT" 2>/dev/null || df -h /srv
docker system df

log "--- Completed weekly Docker prune ---"
