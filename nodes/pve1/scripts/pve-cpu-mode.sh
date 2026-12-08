#!/usr/bin/env bash
# =============================================================================
# pve-cpu-mode.sh
#
# Runtime CPU frequency & power profile controller for Intel Proxmox VE hosts
# (intel_pstate active driver). Lets you keep Intel Turbo Boost enabled in BIOS
# while switching between full performance and cooler/quieter operational modes
# (e.g. when travelling) — with zero BIOS edits or reboots.
#
# Works in two contexts automatically:
#   1. Directly on a bare-metal PVE host (pve1 / pve2): reads/writes local sysfs.
#   2. From ai-tools (LXC container) or with --nodes: fans out over SSH to
#      pve1 and pve2 using the unlocked ai-key-unlock agent.
#
# Presets:
#   status       Show current profile, clocks, governor/EPP, temp, watts & persistence
#   performance  Proxmox default: Turbo ON, max 100%, governor=performance
#   balanced     Turbo ON, max 100%, governor=powersave, EPP=balance_performance
#   quiet        Turbo ON, max 75%,  governor=powersave, EPP=balance_power
#   travel       Turbo OFF (base clock ceiling), governor=powersave, EPP=balance_power
#
# Options:
#   --persist           Persist profile across reboots (/etc/tmpfiles.d/cpu-power.conf)
#   --clear-persist     Remove /etc/tmpfiles.d/cpu-power.conf without changing live mode
#   --max-pct <25..100> Override intel_pstate/max_perf_pct on top of the chosen preset
#   --nodes <n1,n2>     Run remotely via SSH on specified nodes (default from LXC: pve1,pve2)
#   --local             Force local execution (skip container auto-fanout)
#   --dry-run           Print planned sysfs / tmpfiles.d changes without writing
#   -h, --help          Show this help message
#
# Examples:
#   pve-cpu-mode                          # show live status
#   pve-cpu-mode travel --persist         # cool/safe travel mode (survives reboots)
#   pve-cpu-mode quiet                    # 75% soft cap until next reboot
#   pve-cpu-mode performance              # restore stock Proxmox performance (& clear persist)
# =============================================================================
set -euo pipefail

export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

SCRIPT_DIR="$(dirname "$(readlink -f "$0")")"
REPO_DIR="$(cd "$SCRIPT_DIR/../../.." 2>/dev/null && pwd || echo "")"
SSH_CFG="${SSH_CFG:-${REPO_DIR:+$REPO_DIR/shared/ssh/config}}"

PSTATE_DIR="/sys/devices/system/cpu/intel_pstate"
CPU_GLOB="/sys/devices/system/cpu/cpu[0-9]*/cpufreq"
TMPFILES_CONF="/etc/tmpfiles.d/cpu-power.conf"
REMOTE_SCRIPT_PATH="/opt/homelab-repo/nodes/pve1/scripts/pve-cpu-mode.sh"

MODE=""
PERSIST=false
CLEAR_PERSIST=false
KEEP_PERSIST=false
CUSTOM_MAX_PCT=""
TARGET_NODES=""
FORCE_LOCAL=false
DRY_RUN=false

usage() {
    sed -n '2,36p' "$0" | sed 's/^# \{0,1\}//'
}

ORIG_ARGS=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        status|performance|balanced|quiet|travel)
            if [[ -n "$MODE" ]]; then
                echo "ERROR: Multiple modes specified ('$MODE' and '$1')." >&2
                exit 1
            fi
            MODE="$1"
            ORIG_ARGS+=("$1")
            shift
            ;;
        --persist)
            PERSIST=true
            ORIG_ARGS+=("$1")
            shift
            ;;
        --keep-persist)
            KEEP_PERSIST=true
            ORIG_ARGS+=("$1")
            shift
            ;;
        --clear-persist)
            CLEAR_PERSIST=true
            ORIG_ARGS+=("$1")
            shift
            ;;
        --max-pct)
            [[ $# -ge 2 ]] || { echo "ERROR: --max-pct requires a value (25..100)." >&2; exit 1; }
            CUSTOM_MAX_PCT="$2"
            ORIG_ARGS+=("$1" "$2")
            shift 2
            ;;
        --nodes|--node)
            [[ $# -ge 2 ]] || { echo "ERROR: --nodes requires a comma-separated list (e.g. pve1,pve2)." >&2; exit 1; }
            TARGET_NODES="$2"
            shift 2
            ;;
        --all)
            TARGET_NODES="pve1,pve2"
            shift
            ;;
        --local)
            FORCE_LOCAL=true
            shift
            ;;
        --dry-run|-n)
            DRY_RUN=true
            ORIG_ARGS+=("--dry-run")
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "ERROR: Unknown argument: $1" >&2
            usage >&2
            exit 1
            ;;
    esac
done

MODE="${MODE:-status}"

if [[ -n "$CUSTOM_MAX_PCT" ]]; then
    if ! [[ "$CUSTOM_MAX_PCT" =~ ^[0-9]+$ ]] || (( CUSTOM_MAX_PCT < 25 || CUSTOM_MAX_PCT > 100 )); then
        echo "ERROR: --max-pct must be an integer between 25 and 100 (got '$CUSTOM_MAX_PCT')." >&2
        exit 1
    fi
fi

# ── Container / Remote Fan-Out Detection ─────────────────────────────────────
is_container() {
    if command -v systemd-detect-virt >/dev/null 2>&1; then
        systemd-detect-virt --container >/dev/null 2>&1 && return 0
    fi
    grep -qaE 'container=lxc|docker' /proc/1/environ 2>/dev/null && return 0
    return 1
}

if [[ "$FORCE_LOCAL" != "true" ]] && { [[ -n "$TARGET_NODES" ]] || is_container; }; then
    TARGET_NODES="${TARGET_NODES:-pve1,pve2}"
    if [[ -f "${HOME}/.ssh/ai-key-agent.sh" ]]; then
        # shellcheck disable=SC1091
        source "${HOME}/.ssh/ai-key-agent.sh"
    fi
    SSH_OPTS=(-o BatchMode=yes -o ConnectTimeout=5 -o LogLevel=ERROR)
    if [[ -n "$SSH_CFG" && -f "$SSH_CFG" ]]; then
        SSH_OPTS=(-F "$SSH_CFG" "${SSH_OPTS[@]}")
    fi

    IFS=',' read -r -a NODE_ARR <<< "$TARGET_NODES"
    rc=0
    for node in "${NODE_ARR[@]}"; do
        node="${node// /}"
        [[ -n "$node" ]] || continue
        echo "──────────────────── $node ────────────────────"
        if ! ssh "${SSH_OPTS[@]}" "$node" "test -x '$REMOTE_SCRIPT_PATH'"; then
            echo "[ERROR] Cannot reach $node or $REMOTE_SCRIPT_PATH missing (unlock SSH keys with 'ai-key-unlock' and ensure repo is synced)." >&2
            rc=1
            continue
        fi
        if ! ssh "${SSH_OPTS[@]}" "$node" "$REMOTE_SCRIPT_PATH" --local "${ORIG_ARGS[@]}"; then
            rc=1
        fi
    done
    exit "$rc"
fi

# ── Local Bare-Metal Execution ───────────────────────────────────────────────
if [[ ! -d "$PSTATE_DIR" ]]; then
    echo "ERROR: $PSTATE_DIR not found on $(hostname). This script requires the intel_pstate driver." >&2
    exit 1
fi

read_sysfs() {
    [[ -r "$1" ]] && cat "$1" 2>/dev/null || echo "n/a"
}

read_pkg_temp_c() {
    local z
    for z in /sys/class/thermal/thermal_zone*; do
        if [[ -r "$z/type" && "$(cat "$z/type" 2>/dev/null)" == "x86_pkg_temp" ]]; then
            awk '{printf "%.1f", $1/1000}' "$z/temp" 2>/dev/null && return 0
        fi
    done
    local h
    for h in /sys/class/hwmon/hwmon*; do
        if [[ -r "$h/name" && "$(cat "$h/name" 2>/dev/null)" == "coretemp" && -r "$h/temp1_input" ]]; then
            awk '{printf "%.1f", $1/1000}' "$h/temp1_input" 2>/dev/null && return 0
        fi
    done
    echo "n/a"
}

read_rapl_watts() {
    local rapl="/sys/class/powercap/intel-rapl:0/energy_uj"
    [[ -r "$rapl" ]] || { echo "n/a"; return 0; }
    local e1 t1 e2 t2
    e1="$(cat "$rapl" 2>/dev/null)" || { echo "n/a"; return 0; }
    t1="$(date +%s%N)"
    sleep 0.5
    e2="$(cat "$rapl" 2>/dev/null)" || { echo "n/a"; return 0; }
    t2="$(date +%s%N)"
    awk -v e1="$e1" -v e2="$e2" -v t1="$t1" -v t2="$t2" 'BEGIN{
        de = e2 - e1; if (de < 0) de = 0;
        dt = (t2 - t1) / 1e9;
        if (dt > 0) printf "%.2f W", (de / 1e6) / dt; else print "n/a";
    }'
}

infer_profile() {
    local nt="$1" pct="$2" gov="$3" epp="$4" smax="$5" cmax="$6"
    if [[ "$smax" != "$cmax" && "$smax" != "n/a" && "$cmax" != "n/a" ]]; then
        echo "custom (scaling_max_freq capped)"
    elif [[ "$nt" == "0" && "$pct" == "100" && "$gov" == "performance" ]]; then
        echo "performance (Proxmox default)"
    elif [[ "$nt" == "0" && "$pct" == "100" && "$gov" == "powersave" && "$epp" == "balance_performance" ]]; then
        echo "balanced"
    elif [[ "$nt" == "0" && "$pct" == "75" && "$gov" == "powersave" && "$epp" == "balance_power" ]]; then
        echo "quiet (75% max_perf_pct)"
    elif [[ "$nt" == "1" && "$pct" == "100" && "$gov" == "powersave" && "$epp" == "balance_power" ]]; then
        echo "travel (Turbo OFF)"
    else
        echo "custom"
    fi
}

show_status() {
    local cpu_model nt pct gov epp cmax smax base avg_mhz temp watts profile persist_info
    cpu_model="$(awk -F': ' '/^model name/{print $2; exit}' /proc/cpuinfo)"
    nt="$(read_sysfs "$PSTATE_DIR/no_turbo")"
    pct="$(read_sysfs "$PSTATE_DIR/max_perf_pct")"
    gov="$(read_sysfs "/sys/devices/system/cpu/cpu0/cpufreq/scaling_governor")"
    epp="$(read_sysfs "/sys/devices/system/cpu/cpu0/cpufreq/energy_performance_preference")"
    cmax="$(read_sysfs "/sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq")"
    smax="$(read_sysfs "/sys/devices/system/cpu/cpu0/cpufreq/scaling_max_freq")"
    base="$(read_sysfs "/sys/devices/system/cpu/cpu0/cpufreq/base_frequency")"
    avg_mhz="$(awk '/^cpu MHz/{s+=$4; n++} END{if(n>0) printf "%.0f MHz", s/n; else print "n/a"}' /proc/cpuinfo)"
    temp="$(read_pkg_temp_c)"
    watts="$(read_rapl_watts)"
    profile="$(infer_profile "$nt" "$pct" "$gov" "$epp" "$smax" "$cmax")"

    if [[ -f "$TMPFILES_CONF" ]]; then
        local saved_mode
        saved_mode="$(awk -F': ' '/^# Profile:/{print $2; exit}' "$TMPFILES_CONF" 2>/dev/null || true)"
        persist_info="ACTIVE (${TMPFILES_CONF}${saved_mode:+ -> $saved_mode})"
    else
        persist_info="none (reverts to stock performance on reboot)"
    fi

    local turbo_label="ENABLED (no_turbo=0)"
    [[ "$nt" == "1" ]] && turbo_label="DISABLED (no_turbo=1)"

    local base_mhz="n/a" cmax_mhz="n/a" smax_mhz="n/a"
    [[ "$base" =~ ^[0-9]+$ ]] && base_mhz="$((base / 1000)) MHz"
    [[ "$cmax" =~ ^[0-9]+$ ]] && cmax_mhz="$((cmax / 1000)) MHz"
    [[ "$smax" =~ ^[0-9]+$ ]] && smax_mhz="$((smax / 1000)) MHz"

    printf "Host:        %s (%s)\n" "$(hostname)" "${cpu_model:-unknown}"
    printf "Profile:     %s\n" "$profile"
    printf "Turbo Boost: %s | max_perf_pct: %s%%\n" "$turbo_label" "$pct"
    printf "Governor:    %s | EPP: %s\n" "$gov" "$epp"
    printf "Frequencies: base=%s | scaling_max=%s | hw_max=%s | current_avg=%s\n" "$base_mhz" "$smax_mhz" "$cmax_mhz" "$avg_mhz"
    printf "Telemetry:   pkg_temp=%s°C | pkg_power=%s\n" "$temp" "$watts"
    printf "Boot Persist:%s\n" " $persist_info"
}

write_sysfs() {
    local path="$1" val="$2"
    if [[ "$DRY_RUN" == "true" ]]; then
        echo "[DRY-RUN] echo '$val' > $path"
        return 0
    fi
    echo "$val" > "$path"
}

write_all_cpus() {
    local leaf="$1" val="$2"
    if [[ "$DRY_RUN" == "true" ]]; then
        echo "[DRY-RUN] echo '$val' > $CPU_GLOB/$leaf"
        return 0
    fi
    local dir
    for dir in $CPU_GLOB; do
        [[ -w "$dir/$leaf" ]] && echo "$val" > "$dir/$leaf"
    done
}

require_root_unless_dry_run() {
    if [[ "$DRY_RUN" != "true" && "$(id -u)" -ne 0 ]]; then
        echo "ERROR: Modifying CPU parameters requires root (use sudo or --dry-run)." >&2
        exit 1
    fi
}

if [[ "$CLEAR_PERSIST" == "true" && "$MODE" == "status" ]]; then
    require_root_unless_dry_run
    if [[ -f "$TMPFILES_CONF" ]]; then
        if [[ "$DRY_RUN" == "true" ]]; then
            echo "[DRY-RUN] rm -f $TMPFILES_CONF"
        else
            rm -f "$TMPFILES_CONF"
            echo "[OK] Removed boot persistence ($TMPFILES_CONF)."
        fi
    else
        echo "[i] No persistence file present ($TMPFILES_CONF)."
    fi
    show_status
    exit 0
fi

if [[ "$MODE" == "status" ]]; then
    show_status
    exit 0
fi

require_root_unless_dry_run

# ── Resolve Target Parameters for Selected Mode ──────────────────────────────
TARGET_NO_TURBO=0
TARGET_MAX_PCT=100
TARGET_GOV="performance"
TARGET_EPP="performance"

case "$MODE" in
    performance)
        TARGET_NO_TURBO=0
        TARGET_MAX_PCT=100
        TARGET_GOV="performance"
        TARGET_EPP="performance"
        ;;
    balanced)
        TARGET_NO_TURBO=0
        TARGET_MAX_PCT=100
        TARGET_GOV="powersave"
        TARGET_EPP="balance_performance"
        ;;
    quiet)
        TARGET_NO_TURBO=0
        TARGET_MAX_PCT=75
        TARGET_GOV="powersave"
        TARGET_EPP="balance_power"
        ;;
    travel)
        TARGET_NO_TURBO=1
        TARGET_MAX_PCT=100
        TARGET_GOV="powersave"
        TARGET_EPP="balance_power"
        ;;
esac

if [[ -n "$CUSTOM_MAX_PCT" ]]; then
    TARGET_MAX_PCT="$CUSTOM_MAX_PCT"
fi

echo "[+] Applying CPU profile '$MODE' on $(hostname) (no_turbo=$TARGET_NO_TURBO, max_perf_pct=${TARGET_MAX_PCT}%, governor=$TARGET_GOV, epp=$TARGET_EPP)..."

# Order matters for intel_pstate:
# 1. Enable/disable Turbo first and reset scaling_max_freq to cpuinfo_max_freq.
if ! write_sysfs "$PSTATE_DIR/no_turbo" "$TARGET_NO_TURBO" 2>/dev/null; then
    echo "[WARN] Failed to write no_turbo=$TARGET_NO_TURBO (check if Turbo Boost is locked off in BIOS)." >&2
fi

if [[ "$DRY_RUN" != "true" ]]; then
    actual_nt="$(read_sysfs "$PSTATE_DIR/no_turbo")"
    if [[ "$TARGET_NO_TURBO" == "0" && "$actual_nt" == "1" ]]; then
        echo "[WARN] no_turbo remained 1 — Intel Turbo Boost appears locked off in BIOS." >&2
    fi
fi

HW_MAX="$(read_sysfs "/sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq")"
if [[ "$HW_MAX" =~ ^[0-9]+$ ]]; then
    write_all_cpus "scaling_max_freq" "$HW_MAX"
fi

# 2. Set max_perf_pct ceiling.
write_sysfs "$PSTATE_DIR/max_perf_pct" "$TARGET_MAX_PCT"

# 3. Set scaling_governor BEFORE energy_performance_preference (performance
#    governor rejects non-performance EPP values with EINVAL).
write_all_cpus "scaling_governor" "$TARGET_GOV"
if [[ "$TARGET_GOV" != "performance" ]]; then
    write_all_cpus "energy_performance_preference" "$TARGET_EPP"
fi

# ── Handle Reboot Persistence (/etc/tmpfiles.d/cpu-power.conf) ───────────────
if [[ "$CLEAR_PERSIST" == "true" ]] || { [[ "$MODE" == "performance" && -z "$CUSTOM_MAX_PCT" && "$PERSIST" != "true" && "$KEEP_PERSIST" != "true" ]]; }; then
    if [[ -f "$TMPFILES_CONF" ]]; then
        if [[ "$DRY_RUN" == "true" ]]; then
            echo "[DRY-RUN] rm -f $TMPFILES_CONF"
        else
            rm -f "$TMPFILES_CONF"
            echo "[OK] Cleared boot persistence ($TMPFILES_CONF)."
        fi
    fi
elif [[ "$PERSIST" == "true" ]]; then
    PROFILE_DESC="${MODE}${CUSTOM_MAX_PCT:+ (max_perf_pct=${CUSTOM_MAX_PCT}%)}"
    if [[ "$DRY_RUN" == "true" ]]; then
        echo "[DRY-RUN] Write $TMPFILES_CONF for profile '$PROFILE_DESC'"
    else
        {
            echo "# Managed by pve-cpu-mode.sh — Profile: $PROFILE_DESC"
            echo "w $PSTATE_DIR/no_turbo - - - - $TARGET_NO_TURBO"
            echo "w $PSTATE_DIR/max_perf_pct - - - - $TARGET_MAX_PCT"
            for dir in $CPU_GLOB; do
                echo "w $dir/scaling_governor - - - - $TARGET_GOV"
            done
            if [[ "$TARGET_GOV" != "performance" ]]; then
                for dir in $CPU_GLOB; do
                    echo "w $dir/energy_performance_preference - - - - $TARGET_EPP"
                done
            fi
        } > "$TMPFILES_CONF"
        chmod 0644 "$TMPFILES_CONF"
        echo "[OK] Persisted profile '$PROFILE_DESC' to $TMPFILES_CONF."
    fi
elif [[ -f "$TMPFILES_CONF" ]]; then
    echo "[i] Note: $TMPFILES_CONF still exists and will apply on next reboot (pass --persist to overwrite or --clear-persist to remove)."
fi

if [[ "$DRY_RUN" != "true" ]]; then
    echo ""
    show_status
fi
