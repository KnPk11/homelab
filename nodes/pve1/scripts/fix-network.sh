#!/bin/bash
# =============================================================================
# fix-network.sh
#
# Proxmox NIC hang recovery for Intel e1000e (and similar) interfaces.
#
# Why active probing:
#   Passive `ip neigh` checks trigger false positives whenever the host is idle
#   towards the router and Linux garbage-collects the ARP entry (gc_stale_time).
#   This script actively probes off-host physical peers across the NIC, verifies
#   physical link carrier, requires two consecutive failed rounds, and enforces
#   cooldown + circuit-breaker backoff before bouncing the interface.
#
# Usage:
#   fix-network.sh [--dry-run] [--verbose] [--targets "ip1 ip2"]
#
# Cron:
#   * * * * * /opt/homelab-repo/nodes/pve1/scripts/fix-network.sh
#
# Optional host overrides: /etc/default/fix-network
#   INTERFACE="nic0"
#   BRIDGE="vmbr0"
#   TARGETS="192.168.50.1 192.168.50.110"
#   COOLDOWN_SEC=600
#   BACKOFF_COOLDOWN_SEC=1800
#   MAX_CONSECUTIVE_RESETS=3
# =============================================================================
set -u

PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

# ── Defaults (overrideable via /etc/default/fix-network or env) ──────────────
CONFIG_FILE="/etc/default/fix-network"
if [[ -r "$CONFIG_FILE" ]]; then
    # shellcheck disable=SC1090
    source "$CONFIG_FILE"
fi

INTERFACE="${INTERFACE:-nic0}"
BRIDGE="${BRIDGE:-$(ip -4 route show default 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1); exit}}')}"
BRIDGE="${BRIDGE:-vmbr0}"

DEFAULT_GW="$(ip -4 route show default 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="via"){print $(i+1); exit}}')"
DEFAULT_GW="${DEFAULT_GW:-192.168.50.1}"

# Off-host physical peers reachable only over $INTERFACE (local host IPs are
# filtered out automatically so this script is safe on both pve1 and pve2).
TARGETS="${TARGETS:-$DEFAULT_GW 192.168.50.100 192.168.50.110}"

ARP_WAIT_SEC="${ARP_WAIT_SEC:-10}"         # Wait for DELAY -> PROBE -> REACHABLE
RETRY_DELAY_SEC="${RETRY_DELAY_SEC:-10}"   # Delay between strike 1 and strike 2
COOLDOWN_SEC="${COOLDOWN_SEC:-600}"        # 10 min normal cooldown after a reset
BACKOFF_COOLDOWN_SEC="${BACKOFF_COOLDOWN_SEC:-1800}" # 30 min backoff after repeated fails
MAX_CONSECUTIVE_RESETS="${MAX_CONSECUTIVE_RESETS:-3}"

LOG_FILE="${LOG_FILE:-/var/log/network-repair.log}"
LOCK_FILE="${LOCK_FILE:-/var/lock/fix-network.lock}"
STATE_DIR="${STATE_DIR:-/run/fix-network}"
LAST_RESET_FILE="$STATE_DIR/last-reset"
FAIL_COUNT_FILE="$STATE_DIR/consecutive-resets"
CARRIER_WARN_FILE="$STATE_DIR/carrier-down"

DRY_RUN=false
VERBOSE=false

while [[ $# -gt 0 ]]; do
    case "$1" in
        --dry-run)
            DRY_RUN=true
            shift
            ;;
        -v|--verbose)
            VERBOSE=true
            shift
            ;;
        --targets)
            TARGETS="$2"
            shift 2
            ;;
        -h|--help)
            sed -n '2,27p' "$0" | sed 's/^# //' | sed 's/^#//'
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            exit 1
            ;;
    esac
done

log_msg() {
    local msg="$1"
    local ts
    ts="$(date --iso-8601=seconds)"
    if [[ "$DRY_RUN" == "true" ]]; then
        echo "[DRY-RUN] $ts: $msg"
        return 0
    fi
    echo "$ts: $msg" >> "$LOG_FILE"
    logger -t fix-network -- "$msg" 2>/dev/null || true
    if [[ "$VERBOSE" == "true" ]]; then
        echo "$ts: $msg"
    fi
}

vlog() {
    if [[ "$VERBOSE" == "true" ]]; then
        echo "[debug] $*"
    fi
}

# ── Single-instance lock (non-blocking) ──────────────────────────────────────
if [[ "$DRY_RUN" != "true" ]]; then
    mkdir -p "$STATE_DIR"
    exec 9>"$LOCK_FILE"
    if ! flock -n 9; then
        vlog "Another instance holds $LOCK_FILE; exiting."
        exit 0
    fi
fi

# ── Helper: build filtered list of off-host probe targets ────────────────────
LOCAL_IPS=" $(ip -4 -o addr show 2>/dev/null | awk '{split($4,a,"/"); print a[1]}' | tr '\n' ' ') "
PROBE_TARGETS=()
for ip_addr in $TARGETS; do
    if [[ "$LOCAL_IPS" == *" $ip_addr "* ]]; then
        vlog "Skipping local host IP $ip_addr"
        continue
    fi
    PROBE_TARGETS+=("$ip_addr")
done

if [[ ${#PROBE_TARGETS[@]} -eq 0 ]]; then
    log_msg "ERROR: No off-host probe targets remaining after filtering local IPs (TARGETS='$TARGETS')."
    exit 1
fi

# ── Helper: check physical link carrier ──────────────────────────────────────
check_carrier() {
    local operstate="unknown"
    local carrier="0"
    [[ -r "/sys/class/net/$INTERFACE/operstate" ]] && operstate="$(cat "/sys/class/net/$INTERFACE/operstate" 2>/dev/null || echo unknown)"
    [[ -r "/sys/class/net/$INTERFACE/carrier" ]] && carrier="$(cat "/sys/class/net/$INTERFACE/carrier" 2>/dev/null || echo 0)"
    vlog "Interface $INTERFACE operstate=$operstate carrier=$carrier"
    [[ "$carrier" == "1" ]]
}

# ── Helper: get ARP state for an IP on $BRIDGE ───────────────────────────────
arp_state() {
    local ip_addr="$1"
    ip -4 neigh show to "$ip_addr" dev "$BRIDGE" 2>/dev/null | awk '{print $NF; exit}'
}

# ── Helper: active reachability probe for a single off-host IP ───────────────
# Returns 0 if the peer is confirmed reachable over the wire (either ICMP echo
# reply OR fresh L2 ARP REACHABLE). Never trusts STALE/DELAY/empty passively.
probe_target() {
    local ip_addr="$1"
    local allow_fast_path="$2"
    local state

    state="$(arp_state "$ip_addr")"
    vlog "Target $ip_addr initial ARP state: ${state:-<none>}"

    if [[ "$allow_fast_path" == "true" && "$state" == "REACHABLE" ]]; then
        vlog "Target $ip_addr already REACHABLE (fast path)."
        return 0
    fi

    # Send a single ICMP echo to trigger L3 reply or L2 ARP resolution/probe.
    # Even if the peer drops ICMP (e.g. MikroTik gateway), Linux must resolve
    # or re-probe ARP on $BRIDGE -> $INTERFACE.
    if ping -c 1 -W 2 -I "$BRIDGE" "$ip_addr" >/dev/null 2>&1; then
        vlog "Target $ip_addr replied to ICMP ping."
        return 0
    fi

    # ICMP got no reply (expected for firewall-protected peers); check L2 ARP.
    local waited=0
    while true; do
        state="$(arp_state "$ip_addr")"
        vlog "Target $ip_addr ARP state after probe (+${waited}s): ${state:-<none>}"
        case "$state" in
            REACHABLE)
                return 0
                ;;
            DELAY|PROBE|INCOMPLETE)
                if (( waited >= ARP_WAIT_SEC )); then
                    return 1
                fi
                sleep 1
                waited=$((waited + 1))
                ;;
            *)
                # Empty, FAILED, or STALE that failed to transition
                return 1
                ;;
        esac
    done
}

# ── Helper: check all targets (returns 0 if ANY off-host peer responds) ──────
any_target_reachable() {
    local allow_fast_path="$1"
    local ip_addr
    for ip_addr in "${PROBE_TARGETS[@]}"; do
        if probe_target "$ip_addr" "$allow_fast_path"; then
            return 0
        fi
    done
    return 1
}

# ── Helper: check recent kernel e1000e hang messages (forensic context) ──────
kernel_hang_seen() {
    if journalctl -k --since "5 minutes ago" --no-pager 2>/dev/null | grep -qE "Detected Hardware Unit Hang|NETDEV WATCHDOG"; then
        echo "yes"
    else
        echo "no"
    fi
}

# ── Step 1: Verify physical carrier first ────────────────────────────────────
# An e1000e TX hang keeps carrier=1. If carrier=0 (unplugged cable or switch
# powered off), bouncing the NIC cannot help and would only create noise.
if ! check_carrier; then
    if [[ "$DRY_RUN" == "true" ]]; then
        log_msg "Carrier is down on $INTERFACE (cable unplugged or switch offline); skipping bounce."
    elif [[ ! -f "$CARRIER_WARN_FILE" ]]; then
        touch "$CARRIER_WARN_FILE"
        log_msg "Carrier is down on $INTERFACE (cable unplugged or switch offline); skipping bounce."
    fi
    exit 0
fi

if [[ "$DRY_RUN" != "true" && -f "$CARRIER_WARN_FILE" ]]; then
    rm -f "$CARRIER_WARN_FILE"
    log_msg "Physical carrier restored on $INTERFACE."
fi

# ── Step 2: Strike 1 probe (fast path allowed) ───────────────────────────────
if any_target_reachable "true"; then
    if [[ "$DRY_RUN" != "true" && -f "$FAIL_COUNT_FILE" ]]; then
        rm -f "$FAIL_COUNT_FILE"
    fi
    vlog "Network healthy on strike 1."
    exit 0
fi

vlog "Strike 1 failed for all targets (${PROBE_TARGETS[*]}). Sleeping ${RETRY_DELAY_SEC}s before strike 2..."
sleep "$RETRY_DELAY_SEC"

# Re-check carrier before strike 2
if ! check_carrier; then
    vlog "Carrier dropped during retry window; skipping bounce."
    exit 0
fi

# ── Step 3: Strike 2 confirmation (no fast path — force fresh probe) ─────────
if any_target_reachable "false"; then
    if [[ "$DRY_RUN" != "true" && -f "$FAIL_COUNT_FILE" ]]; then
        rm -f "$FAIL_COUNT_FILE"
    fi
    vlog "Network recovered on strike 2; no bounce needed."
    exit 0
fi

# ── Step 4: Cooldown & circuit-breaker check ─────────────────────────────────
NOW="$(date +%s)"
FAIL_COUNT=0
[[ -r "$FAIL_COUNT_FILE" ]] && FAIL_COUNT="$(cat "$FAIL_COUNT_FILE" 2>/dev/null || echo 0)"
[[ "$FAIL_COUNT" =~ ^[0-9]+$ ]] || FAIL_COUNT=0

ACTIVE_COOLDOWN="$COOLDOWN_SEC"
if (( FAIL_COUNT >= MAX_CONSECUTIVE_RESETS )); then
    ACTIVE_COOLDOWN="$BACKOFF_COOLDOWN_SEC"
fi

if [[ "$DRY_RUN" != "true" && -r "$LAST_RESET_FILE" ]]; then
    LAST_RESET="$(cat "$LAST_RESET_FILE" 2>/dev/null || echo 0)"
    [[ "$LAST_RESET" =~ ^[0-9]+$ ]] || LAST_RESET=0
    ELAPSED=$(( NOW - LAST_RESET ))
    if (( ELAPSED < ACTIVE_COOLDOWN )); then
        vlog "In cooldown (${ELAPSED}s/${ACTIVE_COOLDOWN}s, consecutive_resets=$FAIL_COUNT); skipping bounce."
        exit 0
    fi
fi

# ── Step 5: Collect diagnostics & bounce $INTERFACE ──────────────────────────
STATES=""
for ip_addr in "${PROBE_TARGETS[@]}"; do
    st="$(arp_state "$ip_addr")"
    STATES+="${ip_addr}=${st:-none} "
done
KERNEL_HANG="$(kernel_hang_seen)"
TX_TIMEOUTS="$(ethtool -S "$INTERFACE" 2>/dev/null | awk '/tx_timeout_count:/{print $2; exit}')"
TX_TIMEOUTS="${TX_TIMEOUTS:-n/a}"

log_msg "All off-host probes failed twice on $INTERFACE ($BRIDGE) [targets: ${STATES% }| carrier=1 | kernel_hang=$KERNEL_HANG | tx_timeout_count=$TX_TIMEOUTS]. Bouncing $INTERFACE."

if [[ "$DRY_RUN" == "true" ]]; then
    log_msg "Would run: ip link set $INTERFACE down && sleep 3 && ip link set $INTERFACE up"
    exit 0
fi

echo "$NOW" > "$LAST_RESET_FILE"
echo $(( FAIL_COUNT + 1 )) > "$FAIL_COUNT_FILE"

/usr/sbin/ip link set "$INTERFACE" down
sleep 3
/usr/sbin/ip link set "$INTERFACE" up

# Wait up to 10s for physical link carrier to return, then verify recovery
link_wait=0
while (( link_wait < 10 )); do
    if check_carrier; then
        break
    fi
    sleep 1
    link_wait=$((link_wait + 1))
done
sleep 2

if any_target_reachable "false"; then
    rm -f "$FAIL_COUNT_FILE"
    log_msg "Recovery succeeded on $INTERFACE (carrier back in ${link_wait}s; off-host reachability restored)."
else
    log_msg "Recovery bounce completed on $INTERFACE (carrier wait ${link_wait}s), but off-host probes still failing (consecutive_resets=$((FAIL_COUNT + 1)))."
fi
