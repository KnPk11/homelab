#!/bin/bash
# =============================================================================
# lxc-emergency-backup.sh (PLACEHOLDER — NOT YET DEPLOYED)
#
# Creates compressed vzdump snapshots of pve1 LXCs and copies them to pve2's
# local dump directory (/var/lib/vz/dump) for rapid disaster recovery if pve1's
# NVMe fails before the physical PBS SATA HDD is moved across.
#
# Prerequisites before enabling/scheduling:
#   1. Passwordless SSH access from pve1 (root) to TARGET_HOST (pve2).
#   2. pve2 firewall must allow TCP/22 from pve1 (or SSH via management LAN).
#
# Usage:
#   ./lxc-emergency-backup.sh [--dry-run] [--ctids 104,106,109] [--keep 1]
#
# Emergency restore examples on pve2:
#   pct restore 106 /var/lib/vz/dump/vzdump-lxc-106-*.tar.zst --storage local-lvm
#   pct restore 109 /var/lib/vz/dump/vzdump-lxc-109-*.tar.zst --storage local-lvm
#   # For CT 109 (pbs), mount the moved SATA HDD at /mnt/newdrive first.
# =============================================================================
set -euo pipefail

export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

# Configuration (override via environment or CLI flags)
TARGET_HOST="${TARGET_HOST:-root@192.168.50.110}"
TARGET_DIR="${TARGET_DIR:-/var/lib/vz/dump}"
STAGING_DIR="${STAGING_DIR:-/var/tmp/lxc-emergency-backup}"
KEEP_COUNT="${KEEP_COUNT:-1}"
CT_IDS="${CT_IDS:-}" # Empty = auto-discover all CTs from `pct list`
DRY_RUN=false

log() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') $1"
}

usage() {
    sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --dry-run)
            DRY_RUN=true
            shift
            ;;
        --ctids)
            CT_IDS="$2"
            shift 2
            ;;
        --target)
            TARGET_HOST="$2"
            shift 2
            ;;
        --keep)
            KEEP_COUNT="$2"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            usage >&2
            exit 1
            ;;
    esac
done

if ! [[ "$KEEP_COUNT" =~ ^[1-9][0-9]*$ ]]; then
    echo "ERROR: --keep must be a positive integer (got '$KEEP_COUNT')." >&2
    exit 1
fi

cleanup() {
    if [ -d "$STAGING_DIR" ]; then
        rm -rf "$STAGING_DIR"
    fi
}
trap cleanup EXIT

resolve_ctids() {
    if [ -n "$CT_IDS" ]; then
        echo "$CT_IDS" | tr ',' ' '
    else
        pct list | awk 'NR>1 {print $1}' | xargs
    fi
}

prune_remote_for_ct() {
    local vmid=$1
    # Delete older dumps only after the new transfer succeeded, keeping newest KEEP_COUNT.
    ssh -o BatchMode=yes "$TARGET_HOST" bash -s -- "$TARGET_DIR" "$vmid" "$KEEP_COUNT" <<'EOF'
set -euo pipefail
dir="$1"
vmid="$2"
keep="$3"
mapfile -t archives < <(ls -1t "${dir}/vzdump-lxc-${vmid}-"*.tar.zst 2>/dev/null || true)
if [ "${#archives[@]}" -le "$keep" ]; then
    exit 0
fi
for old in "${archives[@]:$keep}"; do
    base="${old%.tar.zst}"
    rm -f "$old" "${base}.log" "${old}.notes"
done
EOF
}

main() {
    local cts
    cts=$(resolve_ctids)
    if [ -z "$cts" ]; then
        log "[!] No LXC containers found to back up."
        exit 0
    fi

    log "--- Starting emergency LXC backup to ${TARGET_HOST}:${TARGET_DIR} (keep=${KEEP_COUNT}) ---"
    log "[i] Target CTs: $cts"

    if [ "$DRY_RUN" = true ]; then
        log "[DRY-RUN] Would verify SSH to ${TARGET_HOST}, run vzdump (--compress zstd --mode snapshot), transfer to ${TARGET_DIR}, and keep ${KEEP_COUNT} per CT."
        exit 0
    fi

    if ! ssh -o BatchMode=yes -o ConnectTimeout=5 "$TARGET_HOST" "mkdir -p '$TARGET_DIR'"; then
        log "[ERROR] SSH preflight to $TARGET_HOST failed. Configure root SSH key + firewall access first."
        exit 1
    fi

    mkdir -p "$STAGING_DIR"

    for vmid in $cts; do
        log "[+] Dumping CT $vmid..."
        rm -f "${STAGING_DIR}/vzdump-lxc-${vmid}-"*

        if ! vzdump "$vmid" --compress zstd --mode snapshot --dumpdir "$STAGING_DIR" --quiet 1; then
            log "[ERROR] vzdump failed for CT $vmid; skipping transfer."
            continue
        fi

        local archive
        archive=$(ls -1t "${STAGING_DIR}/vzdump-lxc-${vmid}-"*.tar.zst 2>/dev/null | head -n 1 || true)
        if [ -z "$archive" ]; then
            log "[ERROR] No archive produced for CT $vmid."
            continue
        fi

        log "    [>] Copying $(basename "$archive") to ${TARGET_HOST}:${TARGET_DIR}/..."
        local base="${archive%.tar.zst}"
        local files=("$archive")
        [ -f "${base}.log" ] && files+=("${base}.log")
        [ -f "${archive}.notes" ] && files+=("${archive}.notes")

        if scp -q -o BatchMode=yes "${files[@]}" "${TARGET_HOST}:${TARGET_DIR}/"; then
            prune_remote_for_ct "$vmid"
            rm -f "${files[@]}"
            log "    [OK] CT $vmid synced and older copies pruned (keep=${KEEP_COUNT})."
        else
            log "[ERROR] Transfer failed for CT $vmid; existing remote copies untouched."
        fi
    done

    log "--- Emergency LXC backup complete ---"
}

main
