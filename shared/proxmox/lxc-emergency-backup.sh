#!/bin/bash
# =============================================================================
# lxc-emergency-backup.sh
#
# Refreshes pve1 -> pve2 disaster-recovery LXC backups directly from ai-tools
# (using the unlocked ai-key-unlock SSH agent — no pve1 -> pve2 SSH key or
# firewall hole required, and zero staging space needed on pve1).
#
# What it does:
#   - Streams zstd vzdump snapshots of pve1 LXCs straight into pve2's
#     /var/lib/vz/dump/ (skipping CT 105 ai-tools by default, since ai-tools is
#     kept as parked CT 905 ai-tools-dr instead of an unencrypted archive).
#   - Prunes older archives on pve2 only after each transfer succeeds (--keep 1).
#   - Optionally refreshes parked CT 905 (ai-tools-dr, stopped, onboot: 0) on
#     pve2 when --refresh-905 is passed.
#
# Usage (from ai-tools after `ai-key-unlock`):
#   ./lxc-emergency-backup.sh [--dry-run] [--ctids 104,106,108,112] [--keep 1]
#   ./lxc-emergency-backup.sh --refresh-905
#   ./lxc-emergency-backup.sh --only-905 [--dry-run]
#
# Emergency restore examples on pve2:
#   pct start 905   # only when pve1 / CT 105 is down (shared Telegram token)
#   pct restore 106 /var/lib/vz/dump/vzdump-lxc-106-*.tar.zst --storage local-lvm
#   pct restore 109 /var/lib/vz/dump/vzdump-lxc-109-*.tar.zst --storage local-lvm
#   # For CT 109 (pbs), mount the moved SATA HDD at /mnt/newdrive first.
# =============================================================================
set -euo pipefail

export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

SCRIPT_DIR="$(dirname "$(readlink -f "$0")")"
REPO_DIR="$(cd "$SCRIPT_DIR/../../.." && pwd)"
SSH_CFG="${SSH_CFG:-$REPO_DIR/shared/ssh/config}"

# Shared agent env from ai-key-unlock
if [[ -f "${HOME}/.ssh/ai-key-agent.sh" ]]; then
    # shellcheck disable=SC1091
    source "${HOME}/.ssh/ai-key-agent.sh"
fi

# Configuration (override via environment or CLI flags)
SOURCE_HOST="${SOURCE_HOST:-pve1}"
TARGET_HOST="${TARGET_HOST:-pve2}"
TARGET_DIR="${TARGET_DIR:-/var/lib/vz/dump}"
KEEP_COUNT="${KEEP_COUNT:-1}"
CT_IDS="${CT_IDS:-}"                 # Empty = auto-discover on SOURCE_HOST minus EXCLUDE_CTIDS
EXCLUDE_CTIDS="${EXCLUDE_CTIDS:-105}" # Skip CT 105 (ai-tools) by default
DR_SOURCE_CTID="${DR_SOURCE_CTID:-105}"
DR_TARGET_CTID="${DR_TARGET_CTID:-905}"
DR_HOSTNAME="${DR_HOSTNAME:-ai-tools-dr}"
DR_IP="${DR_IP:-192.168.50.115/24}"
DR_GW="${DR_GW:-192.168.50.1}"

DRY_RUN=false
REFRESH_DR=false
ONLY_DR=false

log() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') $1"
}

usage() {
    sed -n '2,27p' "$0" | sed 's/^# \{0,1\}//'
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
        --exclude)
            EXCLUDE_CTIDS="$2"
            shift 2
            ;;
        --source)
            SOURCE_HOST="$2"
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
        --refresh-905)
            REFRESH_DR=true
            shift
            ;;
        --only-905)
            REFRESH_DR=true
            ONLY_DR=true
            shift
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

SSH_OPTS=(-o BatchMode=yes -o ConnectTimeout=5 -o LogLevel=ERROR)
if [[ -f "$SSH_CFG" ]]; then
    SSH_OPTS=(-F "$SSH_CFG" "${SSH_OPTS[@]}")
fi

run_src() {
    ssh "${SSH_OPTS[@]}" "$SOURCE_HOST" "$@"
}

run_dst() {
    ssh "${SSH_OPTS[@]}" "$TARGET_HOST" "$@"
}

preflight_ssh() {
    if ! run_src "true" >/dev/null 2>&1; then
        log "[ERROR] Cannot SSH to $SOURCE_HOST. Run 'ai-key-unlock' first."
        exit 1
    fi
    if ! run_dst "true" >/dev/null 2>&1; then
        log "[ERROR] Cannot SSH to $TARGET_HOST. Run 'ai-key-unlock' first."
        exit 1
    fi
}

resolve_ctids() {
    if [[ -n "$CT_IDS" ]]; then
        echo "$CT_IDS" | tr ',' ' '
        return 0
    fi
    local excl=" $(echo "$EXCLUDE_CTIDS" | tr ',' ' ') "
    local all_cts ct out=()
    all_cts="$(run_src "pct list | awk 'NR>1 {print \$1}'")"
    for ct in $all_cts; do
        if [[ "$excl" == *" $ct "* ]]; then
            continue
        fi
        out+=("$ct")
    done
    echo "${out[*]:-}"
}

prune_remote_for_ct() {
    local vmid="$1"
    run_dst bash -s -- "$TARGET_DIR" "$vmid" "$KEEP_COUNT" <<'EOF'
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

refresh_dr_ct() {
    log "--- Refreshing parked DR container CT ${DR_TARGET_CTID} (${DR_HOSTNAME}) on ${TARGET_HOST} from ${SOURCE_HOST} CT ${DR_SOURCE_CTID} ---"

    local status
    status="$(run_dst "pct status ${DR_TARGET_CTID} 2>/dev/null || echo 'status: absent'")"
    if [[ "$status" == *"running"* ]]; then
        log "[ERROR] CT ${DR_TARGET_CTID} on ${TARGET_HOST} is currently RUNNING! Refusing to overwrite an active container."
        exit 1
    fi

    local existing_mac=""
    existing_mac="$(run_dst "pct config ${DR_TARGET_CTID} 2>/dev/null | sed -n 's/.*hwaddr=\([^,]*\).*/\1/p' | head -n 1" || true)"

    if [[ "$DRY_RUN" == "true" ]]; then
        log "[DRY-RUN] Would stream live snapshot of ${SOURCE_HOST} CT ${DR_SOURCE_CTID} -> ${TARGET_HOST} CT ${DR_TARGET_CTID} (${DR_HOSTNAME}, ${DR_IP}, onboot: 0, stopped, mac=${existing_mac:-<new>}) and delete temp archive."
        return 0
    fi

    local tmp_archive="/var/tmp/ct${DR_SOURCE_CTID}-dr-refresh.tar.zst"
    log "[+] Streaming live snapshot of CT ${DR_SOURCE_CTID} -> ${TARGET_HOST}:${tmp_archive}..."
    # Keep the stream in a temp file until vzdump exits 0. Publishing it inside
    # the pipe would keep a truncated archive when the producer dies after cat
    # has already finished.
    if ! run_src "vzdump ${DR_SOURCE_CTID} --mode snapshot --compress zstd --stdout --quiet 1" \
       | run_dst "cat > '${tmp_archive}'"; then
        log "[ERROR] Failed streaming CT ${DR_SOURCE_CTID}; cleaning up temp archive."
        run_dst "rm -f '${tmp_archive}'" || true
        exit 1
    fi
    if ! run_dst "zstd -t '${tmp_archive}' >/dev/null"; then
        log "[ERROR] CT ${DR_SOURCE_CTID} archive failed zstd -t; not restoring."
        run_dst "rm -f '${tmp_archive}'" || true
        exit 1
    fi

    local net0="name=eth0,bridge=vmbr0,firewall=1,gw=${DR_GW},ip=${DR_IP},type=veth"
    if [[ -n "$existing_mac" ]]; then
        net0="name=eth0,bridge=vmbr0,firewall=1,gw=${DR_GW},hwaddr=${existing_mac},ip=${DR_IP},type=veth"
    fi

    log "[+] Restoring CT ${DR_TARGET_CTID} on ${TARGET_HOST} and deleting temp archive..."
    run_dst bash -s -- "$DR_TARGET_CTID" "$tmp_archive" "$DR_HOSTNAME" "$net0" <<'EOF'
set -euo pipefail
ctid="$1"
archive="$2"
hostname="$3"
net0="$4"
trap 'rm -f "$archive"' EXIT
pct restore "$ctid" "$archive" \
  --force 1 \
  --storage local-lvm \
  --unprivileged 1 \
  --hostname "$hostname" \
  --onboot 0 \
  --features nesting=1 \
  --net0 "$net0"
pct set "$ctid" --protection 0
rm -f "$archive"
EOF
    log "[OK] CT ${DR_TARGET_CTID} (${DR_HOSTNAME}) refreshed and kept stopped on ${TARGET_HOST}."
}

main() {
    preflight_ssh

    if [[ "$ONLY_DR" != "true" ]]; then
        local cts
        cts="$(resolve_ctids)"
        if [[ -z "$cts" ]]; then
            log "[!] No LXC containers found to back up."
        else
            log "--- Starting emergency LXC backup: ${SOURCE_HOST} -> ${TARGET_HOST}:${TARGET_DIR} (keep=${KEEP_COUNT}) ---"
            log "[i] Target CTs: $cts (excluded: ${EXCLUDE_CTIDS:-none})"

            if [[ "$DRY_RUN" == "true" ]]; then
                log "[DRY-RUN] Would stream zstd vzdump snapshots for [$cts] directly to ${TARGET_HOST}:${TARGET_DIR} and prune to keep=${KEEP_COUNT}."
            else
                run_dst "mkdir -p '$TARGET_DIR'"
                local failed=0
                for vmid in $cts; do
                    local ts dest
                    ts="$(date +%Y_%m_%d-%H_%M_%S)"
                    dest="${TARGET_DIR}/vzdump-lxc-${vmid}-${ts}.tar.zst"
                    log "[+] Streaming CT ${vmid} -> ${TARGET_HOST}:${dest}..."
                    # Rename only after vzdump exits 0 and zstd -t accepts the
                    # temp file. A failure must not leave a newer truncated
                    # archive for --keep 1 to treat as the good copy.
                    local accepted=false
                    if run_src "vzdump ${vmid} --mode snapshot --compress zstd --stdout --quiet 1" \
                       | run_dst "cat > '${dest}.tmp'"; then
                        if run_dst "zstd -t '${dest}.tmp' >/dev/null && mv '${dest}.tmp' '${dest}'"; then
                            accepted=true
                        fi
                    fi
                    if [[ "$accepted" == "true" ]]; then
                        prune_remote_for_ct "$vmid"
                        local sz
                        sz="$(run_dst "du -h '${dest}' | awk '{print \$1}'")"
                        log "    [OK] CT ${vmid} synced (${sz}) and older copies pruned (keep=${KEEP_COUNT})."
                    else
                        log "[ERROR] Transfer failed for CT ${vmid}; removing the partial file and leaving existing copies untouched."
                        run_dst "rm -f '${dest}.tmp'" || true
                        failed=$((failed + 1))
                    fi
                done

                if (( failed > 0 )); then
                    log "[!] Completed with ${failed} failed container(s)."
                    exit 1
                fi
                log "--- Emergency LXC backup complete ---"
            fi
        fi
    fi

    if [[ "$REFRESH_DR" == "true" ]]; then
        refresh_dr_ct
    fi
}

main
