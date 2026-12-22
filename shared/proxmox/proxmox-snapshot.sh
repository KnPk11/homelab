#!/bin/bash
# =============================================================================
# Proxmox Scheduled Snapshot Script
#
# Scheduled snapshots for all VMs and CTs (name S-YYYY-MM-DD) with retention.
# Cleanup removes any snapshot older than RETENTION_DAYS by creation date,
# except snapshots prefixed with "keep-".
# PATH set for cron; include-RAM off by default.
#
# Usage:
#   0 2 * * * /path/to/proxmox-snapshot.sh   # daily 02:00
# =============================================================================
set -e

# Ensure PATH includes Proxmox sbin directories for cron execution
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

# Configuration
SNAP_NAME="S-$(date +%Y-%m-%d)"
DESCRIPTION="Automated snapshot $(date +%Y-%m-%d)"
INCLUDE_RAM=0 # 0 = No RAM (fast), 1 = Include RAM (slow, more space)
SLEEP_DELAY=60 # Seconds to wait between snapshots to reduce IO stress
RETENTION_DAYS=14 # Days to keep snapshots (~14 days / 2 weeks)

log() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') $1"
}

cleanup_old_snapshots() {
    local vmid=$1
    local type=$2 # qm or pct
    local cutoff_date=$(date -d "$RETENTION_DAYS days ago" +%Y%m%d)

    log "[-] Checking for old snapshots for $vmid..."

    # Parse "qm listsnapshot" / "pct listsnapshot" output.
    # Real format (linear or branched tree):
    #   `-> S-2026-05-01    2026-05-01 02:00:03 description
    #   |   `-> pre-upgrade 2026-05-02 10:15:00 manual checkpoint
    #   `-> current                             You are here!
    # Locate the "`->" marker to handle indented/branched trees, then read
    # snapshot name ($(i+1)) and creation date YYYY-MM-DD ($(i+2)).
    local snaps
    snaps=$($type listsnapshot "$vmid" 2>/dev/null | \
            awk '{
                for (i = 1; i <= NF - 2; i++) {
                    if ($i == "`->") {
                        name = $(i + 1)
                        dt = $(i + 2)
                        if (name != "current" && dt ~ /^[0-9]{4}-[0-9]{2}-[0-9]{2}$/) {
                            print name "\t" dt
                        }
                        break
                    }
                }
            }') || true

    if [ -z "$snaps" ]; then
        log "    [i] No dated snapshots found."
        return 0
    fi

    local snap snap_date snap_date_str
    while IFS=$'\t' read -r snap snap_date; do
        [ -z "$snap" ] && continue

        if [[ "$snap" == keep-* ]]; then
            log "    [i] Preserving pinned snapshot $snap ($snap_date)."
            continue
        fi

        snap_date_str="${snap_date//-/}"

        if [[ "$snap_date_str" =~ ^[0-9]{8}$ ]] && [ "$snap_date_str" -lt "$cutoff_date" ]; then
            log "    [!] Snapshot $snap ($snap_date) is older than $RETENTION_DAYS days. Deleting..."
            if $type delsnapshot "$vmid" "$snap"; then
                log "    [OK] Deleted $snap."
            else
                log "    [ERROR] Failed to delete $snap."
            fi
        fi
    done <<< "$snaps"
}

log "--- Starting Automated Snapshots (Safe Mode: ${SLEEP_DELAY}s delay) ---"

# 1. Snapshot Virtual Machines (QEMU)
VMS=$(qm list | awk 'NR>1 {print $1}')
for vmid in $VMS; do
    log "[+] Processing VM $vmid..."

    # Skip parked/fallback VMs (stopped with explicit onboot: 0 in active config)
    if qm status "$vmid" 2>/dev/null | grep -q "status: stopped" && \
       qm config "$vmid" 2>/dev/null | grep -Eq "^onboot:[[:space:]]*0([[:space:]]|$)"; then
        log "    [i] VM $vmid is stopped with onboot: 0 (parked fallback). Skipping snapshot and leaving existing snapshots in place."
        continue
    fi
    
    # Check if snapshot already exists
    snap_ok=0
    if qm listsnapshot "$vmid" | grep -q "$SNAP_NAME"; then
        log "    [!] Snapshot $SNAP_NAME already exists for VM $vmid. Skipping."
        snap_ok=1
    else
        # Perform snapshot
        if qm snapshot "$vmid" "$SNAP_NAME" --description "$DESCRIPTION" --vmstate "$INCLUDE_RAM"; then
            log "    [OK] VM $vmid snapshotted successfully."
            snap_ok=1
            log "    [Wait] Sleeping for $SLEEP_DELAY seconds..."
            sleep "$SLEEP_DELAY"
        else
            log "    [ERROR] Failed to snapshot VM $vmid. Skipping cleanup to preserve existing snapshots."
        fi
    fi

    # Cleanup old snapshots only when today's snapshot is present
    if [ "$snap_ok" -eq 1 ]; then
        cleanup_old_snapshots "$vmid" "qm"
    fi
done

# 2. Snapshot Containers (LXC)
CTS=$(pct list | awk 'NR>1 {print $1}')
for vmid in $CTS; do
    log "[+] Processing Container $vmid..."

    # Skip parked/fallback containers (stopped with explicit onboot: 0 in active config)
    if pct status "$vmid" 2>/dev/null | grep -q "status: stopped" && \
       pct config "$vmid" 2>/dev/null | grep -Eq "^onboot:[[:space:]]*0([[:space:]]|$)"; then
        log "    [i] Container $vmid is stopped with onboot: 0 (parked fallback). Skipping snapshot and leaving existing snapshots in place."
        continue
    fi
    
    # Skip containers with raw directory bind mounts (Proxmox cannot snapshot directory bind mounts)
    if pct config "$vmid" | grep -E '^mp[0-9]*: /' >/dev/null 2>&1; then
        log "    [i] Container $vmid has directory bind mounts. Skipping local snapshot (backed up via PBS)."
        cleanup_old_snapshots "$vmid" "pct"
        continue
    fi

    # Check if snapshot already exists
    snap_ok=0
    if pct listsnapshot "$vmid" | grep -q "$SNAP_NAME"; then
        log "    [!] Snapshot $SNAP_NAME already exists for Container $vmid. Skipping."
        snap_ok=1
    else
        # Perform snapshot
        if pct snapshot "$vmid" "$SNAP_NAME" --description "$DESCRIPTION"; then
            log "    [OK] Container $vmid snapshotted successfully."
            snap_ok=1
            log "    [Wait] Sleeping for $SLEEP_DELAY seconds..."
            sleep "$SLEEP_DELAY"
        else
            log "    [ERROR] Failed to snapshot Container $vmid. Skipping cleanup to preserve existing snapshots."
        fi
    fi

    # Cleanup old snapshots only when today's snapshot is present
    if [ "$snap_ok" -eq 1 ]; then
        cleanup_old_snapshots "$vmid" "pct"
    fi
done

log "--- All Snapshot Tasks Completed ---"
