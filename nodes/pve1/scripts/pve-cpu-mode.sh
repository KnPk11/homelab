#!/usr/bin/env bash
# =============================================================================
# pve-cpu-mode.sh
#
# Runtime CPU frequency, power profile controller & telemetry sampler for Intel
# Proxmox VE hosts (intel_pstate active driver). Lets you keep Intel Turbo Boost
# enabled in BIOS while switching between full performance and cooler/quieter
# operational modes (e.g. when travelling) — and benchmark average watts,
# clocks, utilisation, and temperatures over time.
#
# Works in two contexts automatically:
#   1. Directly on a bare-metal PVE host (pve1 / pve2): reads/writes local sysfs.
#   2. From ai-tools (LXC container) or with --nodes: fans out over SSH to
#      pve1 and pve2 using the unlocked ai-key-unlock agent (runs in parallel
#      when sampling multiple nodes so windows overlap identically).
#
# Commands / Presets:
#   status               Show current profile, clocks, governor/EPP, temp, watts & persist
#   sample [sec]         Measure mean/min/max watts, Wh, clocks, CPU%, intr/s & temps
#                        over <sec> (default: 60s; aliases: bench, monitor)
#   performance          Proxmox default: Turbo ON, max 100%, governor=performance
#   balanced             Turbo ON, max 100%, governor=powersave, EPP=balance_performance
#   quiet                Turbo ON, max 75%,  governor=powersave, EPP=balance_power
#   travel               Turbo OFF (base clock ceiling), governor=powersave, EPP=balance_power
#
# Options:
#   --duration <sec>     Sampling duration for 'sample' (default: 60)
#   --interval, -i <sec> Sampling interval for 'sample' (default: 5)
#   --quiet, -q          Print only the final summary in 'sample' (hide interval rows)
#   --persist            Persist profile across reboots (/etc/tmpfiles.d/cpu-power.conf)
#   --clear-persist      Remove /etc/tmpfiles.d/cpu-power.conf without changing live mode
#   --max-pct <25..100>  Override intel_pstate/max_perf_pct on top of the chosen preset
#   --nodes <n1,n2>      Run remotely via SSH on specified nodes (default from LXC: pve1,pve2)
#   --local              Force local execution (skip container auto-fanout)
#   --dry-run            Print planned sysfs / tmpfiles.d changes without writing
#   -h, --help           Show this help message
#
# Examples:
#   pve-cpu-mode                          # show live status
#   pve-cpu-mode sample 60                # 60s energy/clock/temp benchmark (5s interval)
#   pve-cpu-mode sample 300 -i 10 -q      # 5-min quiet sample (summary only)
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
SAMPLE_DURATION=60
SAMPLE_INTERVAL=5
SAMPLE_QUIET=false

usage() {
    sed -n '2,45p' "$0" | sed 's/^# \{0,1\}//'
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
        sample|bench|monitor)
            if [[ -n "$MODE" ]]; then
                echo "ERROR: Multiple modes specified ('$MODE' and '$1')." >&2
                exit 1
            fi
            MODE="sample"
            ORIG_ARGS+=("sample")
            shift
            # Optional positional duration right after sample/bench/monitor
            if [[ $# -gt 0 && "$1" =~ ^[0-9]+$ ]]; then
                SAMPLE_DURATION="$1"
                ORIG_ARGS+=("$1")
                shift
            fi
            ;;
        --duration|-d)
            [[ $# -ge 2 ]] || { echo "ERROR: --duration requires seconds." >&2; exit 1; }
            SAMPLE_DURATION="$2"
            ORIG_ARGS+=("--duration" "$2")
            shift 2
            ;;
        --interval|-i)
            [[ $# -ge 2 ]] || { echo "ERROR: --interval requires seconds." >&2; exit 1; }
            SAMPLE_INTERVAL="$2"
            ORIG_ARGS+=("--interval" "$2")
            shift 2
            ;;
        --quiet|-q)
            SAMPLE_QUIET=true
            ORIG_ARGS+=("--quiet")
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

if [[ "$MODE" == "sample" ]]; then
    if ! [[ "$SAMPLE_DURATION" =~ ^[0-9]+$ ]] || (( SAMPLE_DURATION < 1 )); then
        echo "ERROR: sample duration must be a positive integer in seconds (got '$SAMPLE_DURATION')." >&2
        exit 1
    fi
    if ! [[ "$SAMPLE_INTERVAL" =~ ^[0-9]+$ ]] || (( SAMPLE_INTERVAL < 1 )); then
        echo "ERROR: --interval must be a positive integer in seconds (got '$SAMPLE_INTERVAL')." >&2
        exit 1
    fi
    if (( SAMPLE_INTERVAL > SAMPLE_DURATION )); then
        SAMPLE_INTERVAL="$SAMPLE_DURATION"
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

    IFS=',' read -r -a RAW_NODES <<< "$TARGET_NODES"
    NODE_ARR=()
    for n in "${RAW_NODES[@]}"; do
        n="${n// /}"
        [[ -n "$n" ]] && NODE_ARR+=("$n")
    done

    # Parallel fan-out when sampling >1 node so both hosts cover the exact same window
    if [[ "$MODE" == "sample" && "${#NODE_ARR[@]}" -gt 1 ]]; then
        echo "[i] Sampling ${NODE_ARR[*]} in parallel for ${SAMPLE_DURATION}s (interval ${SAMPLE_INTERVAL}s)..."
        TMP_DIR="$(mktemp -d /tmp/pve-cpu-sample.XXXXXX)"
        PIDS=()
        cleanup_remote() {
            for p in "${PIDS[@]:-}"; do
                kill "$p" 2>/dev/null || true
            done
            rm -rf "$TMP_DIR"
        }
        trap cleanup_remote EXIT INT TERM

        rc=0
        for node in "${NODE_ARR[@]}"; do
            (
                if ! ssh "${SSH_OPTS[@]}" "$node" "test -x '$REMOTE_SCRIPT_PATH'"; then
                    echo "[ERROR] Cannot reach $node or $REMOTE_SCRIPT_PATH missing (unlock SSH keys with 'ai-key-unlock' and ensure repo is synced)."
                    exit 1
                fi
                ssh "${SSH_OPTS[@]}" "$node" "$REMOTE_SCRIPT_PATH" --local "${ORIG_ARGS[@]}"
            ) >"$TMP_DIR/$node.out" 2>&1 &
            PIDS+=($!)
        done

        idx=0
        for p in "${PIDS[@]}"; do
            if ! wait "$p"; then
                rc=1
            fi
            node="${NODE_ARR[$idx]}"
            echo "──────────────────── $node ────────────────────"
            cat "$TMP_DIR/$node.out"
            idx=$((idx + 1))
        done
        trap - EXIT INT TERM
        rm -rf "$TMP_DIR"
        exit "$rc"
    fi

    rc=0
    for node in "${NODE_ARR[@]}"; do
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
    [[ -r "$rapl" ]] || { echo "n/a (need root)"; return 0; }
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

current_profile_label() {
    local nt pct gov epp cmax smax
    nt="$(read_sysfs "$PSTATE_DIR/no_turbo")"
    pct="$(read_sysfs "$PSTATE_DIR/max_perf_pct")"
    gov="$(read_sysfs "/sys/devices/system/cpu/cpu0/cpufreq/scaling_governor")"
    epp="$(read_sysfs "/sys/devices/system/cpu/cpu0/cpufreq/energy_performance_preference")"
    cmax="$(read_sysfs "/sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq")"
    smax="$(read_sysfs "/sys/devices/system/cpu/cpu0/cpufreq/scaling_max_freq")"
    infer_profile "$nt" "$pct" "$gov" "$epp" "$smax" "$cmax"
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

# ── Single-process Python telemetry sampler (near-zero observer effect) ──────
run_sample() {
    local profile_lbl
    profile_lbl="$(current_profile_label)"
    python3 - "$SAMPLE_DURATION" "$SAMPLE_INTERVAL" "$SAMPLE_QUIET" "$profile_lbl" <<'PY'
import glob
import os
import signal
import socket
import sys
import time

duration = int(sys.argv[1])
interval = int(sys.argv[2])
quiet = sys.argv[3].lower() == "true"
profile = sys.argv[4]
host = socket.gethostname()

stop_requested = False
def _handle_sig(_sig, _frm):
    global stop_requested
    stop_requested = True

signal.signal(signal.SIGINT, _handle_sig)
signal.signal(signal.SIGTERM, _handle_sig)

def read_text(path):
    try:
        with open(path, "r") as f:
            return f.read().strip()
    except OSError:
        return None

def read_int(path):
    v = read_text(path)
    try:
        return int(v) if v is not None else None
    except ValueError:
        return None

# Discover RAPL zones (package + optional core/uncore subzones)
pkg_uj_path = "/sys/class/powercap/intel-rapl:0/energy_uj"
pkg_max_uj = read_int("/sys/class/powercap/intel-rapl:0/max_energy_range_uj") or (1 << 32)
has_rapl = read_int(pkg_uj_path) is not None

core_uj_path = None
core_max_uj = pkg_max_uj
for sub in sorted(glob.glob("/sys/class/powercap/intel-rapl:0:*")):
    if read_text(os.path.join(sub, "name")) == "core":
        if read_int(os.path.join(sub, "energy_uj")) is not None:
            core_uj_path = os.path.join(sub, "energy_uj")
            core_max_uj = read_int(os.path.join(sub, "max_energy_range_uj")) or pkg_max_uj
        break

# Discover CPU package & core temp sensors
pkg_temp_path = None
for z in sorted(glob.glob("/sys/class/thermal/thermal_zone*")):
    if read_text(os.path.join(z, "type")) == "x86_pkg_temp":
        pkg_temp_path = os.path.join(z, "temp")
        break

core_temp_paths = []
for h in sorted(glob.glob("/sys/class/hwmon/hwmon*")):
    if read_text(os.path.join(h, "name")) == "coretemp":
        if pkg_temp_path is None and os.path.exists(os.path.join(h, "temp1_input")):
            pkg_temp_path = os.path.join(h, "temp1_input")
        for lbl_p in sorted(glob.glob(os.path.join(h, "temp*_label"))):
            lbl = read_text(lbl_p) or ""
            if lbl.startswith("Core"):
                inp = lbl_p[:-6] + "_input"
                if os.path.exists(inp):
                    core_temp_paths.append(inp)
        break

# Passive NVMe sysfs temp (never touches /dev/sd* so hd-idle SATA HDDs stay asleep)
nvme_temp_path = None
for p in sorted(glob.glob("/sys/class/nvme/nvme*/hwmon*/temp1_input")):
    if read_int(p) is not None:
        nvme_temp_path = p
        break

throttle_path = "/sys/devices/system/cpu/cpu0/thermal_throttle/package_throttle_count"

def read_proc_stat():
    busy = iowait = total = intr = ctxt = 0
    try:
        with open("/proc/stat", "r") as f:
            for line in f:
                if line.startswith("cpu "):
                    parts = [int(x) for x in line.split()[1:]]
                    # user, nice, system, idle, iowait, irq, softirq, steal
                    idle = parts[3] if len(parts) > 3 else 0
                    iow = parts[4] if len(parts) > 4 else 0
                    tot = sum(parts[:8])
                    busy = tot - idle - iow
                    iowait = iow
                    total = tot
                elif line.startswith("intr "):
                    intr = int(line.split()[1])
                elif line.startswith("ctxt "):
                    ctxt = int(line.split()[1])
    except OSError:
        pass
    return busy, iowait, total, intr, ctxt

def read_waking_mhz():
    vals = []
    try:
        with open("/proc/cpuinfo", "r") as f:
            for line in f:
                if line.startswith("cpu MHz"):
                    vals.append(float(line.split(":", 1)[1]))
    except OSError:
        pass
    return (sum(vals) / len(vals)) if vals else 0.0

def read_pkg_c():
    v = read_int(pkg_temp_path) if pkg_temp_path else None
    return (v / 1000.0) if v is not None else None

def read_core_max_c():
    vals = [read_int(p) for p in core_temp_paths]
    vals = [v / 1000.0 for v in vals if v is not None]
    return max(vals) if vals else None

def read_nvme_c():
    v = read_int(nvme_temp_path) if nvme_temp_path else None
    return (v / 1000.0) if v is not None else None

def uj_delta(prev_v, now_v, max_range):
    if prev_v is None or now_v is None:
        return 0
    if now_v >= prev_v:
        return now_v - prev_v
    return (max_range - prev_v) + now_v

cpu_model = "unknown"
try:
    with open("/proc/cpuinfo", "r") as f:
        for line in f:
            if line.startswith("model name"):
                cpu_model = line.split(":", 1)[1].strip()
                break
except OSError:
    pass

gov = read_text("/sys/devices/system/cpu/cpu0/cpufreq/scaling_governor") or "n/a"
epp = read_text("/sys/devices/system/cpu/cpu0/cpufreq/energy_performance_preference") or "n/a"
nt = read_text("/sys/devices/system/cpu/intel_pstate/no_turbo") or "n/a"
pct = read_text("/sys/devices/system/cpu/intel_pstate/max_perf_pct") or "n/a"

print(f"Host:    {host} ({cpu_model})")
print(f"Profile: {profile} [no_turbo={nt}, max_perf_pct={pct}%, gov={gov}, epp={epp}]")
if not has_rapl:
    print("Note:    Intel RAPL energy counter unreadable (run as root for Watt/Wh metrics).")

if not quiet:
    print("")
    hdr = f"{'Elapsed':<8} {'Pkg(W)':<8} {'Core(W)':<8} {'Busy%':<7} {'WakeMHz':<8} {'EffMHz':<8} {'Pkg(C)':<7} {'NVMe(C)':<8} {'Intr/s':<8}"
    print(hdr)
    print("-" * len(hdr))

t_start = time.monotonic()
prev_t = t_start
prev_pkg_uj = read_int(pkg_uj_path) if has_rapl else None
prev_core_uj = read_int(core_uj_path) if core_uj_path else None
prev_busy, prev_iow, prev_tot, prev_intr, prev_ctxt = read_proc_stat()
start_thr = read_int(throttle_path)

total_pkg_uj = 0
total_core_uj = 0
total_busy_ticks = 0
total_iow_ticks = 0
total_all_ticks = 0
total_intr = 0
total_ctxt = 0

pkg_watts_samples = []
core_watts_samples = []
busy_samples = []
wake_mhz_samples = []
eff_mhz_samples = []
pkg_c_samples = []
nvme_c_samples = []
peak_core_c = None

elapsed_target = 0
while elapsed_target < duration and not stop_requested:
    step = min(interval, duration - elapsed_target)
    elapsed_target += step
    target_mono = t_start + elapsed_target
    while not stop_requested:
        rem = target_mono - time.monotonic()
        if rem <= 0:
            break
        time.sleep(min(rem, 0.5))
    if stop_requested and (time.monotonic() - prev_t) < 0.25:
        break

    now_t = time.monotonic()
    dt = now_t - prev_t
    if dt <= 0:
        continue

    now_pkg_uj = read_int(pkg_uj_path) if has_rapl else None
    now_core_uj = read_int(core_uj_path) if core_uj_path else None
    now_busy, now_iow, now_tot, now_intr, now_ctxt = read_proc_stat()

    d_pkg_uj = uj_delta(prev_pkg_uj, now_pkg_uj, pkg_max_uj)
    d_core_uj = uj_delta(prev_core_uj, now_core_uj, core_max_uj)
    total_pkg_uj += d_pkg_uj
    total_core_uj += d_core_uj

    d_busy = max(0, now_busy - prev_busy)
    d_iow = max(0, now_iow - prev_iow)
    d_tot = max(1, now_tot - prev_tot)
    d_intr = max(0, now_intr - prev_intr)
    d_ctxt = max(0, now_ctxt - prev_ctxt)

    total_busy_ticks += d_busy
    total_iow_ticks += d_iow
    total_all_ticks += d_tot
    total_intr += d_intr
    total_ctxt += d_ctxt

    pkg_w = (d_pkg_uj / 1e6) / dt if has_rapl else None
    core_w = (d_core_uj / 1e6) / dt if core_uj_path else None
    busy_pct = 100.0 * d_busy / d_tot
    wake_mhz = read_waking_mhz()
    eff_mhz = wake_mhz * (busy_pct / 100.0)
    pkg_c = read_pkg_c()
    cmax = read_core_max_c()
    if cmax is not None:
        peak_core_c = cmax if peak_core_c is None else max(peak_core_c, cmax)
    nvme_c = read_nvme_c()
    intr_s = d_intr / dt

    if pkg_w is not None:
        pkg_watts_samples.append(pkg_w)
    if core_w is not None:
        core_watts_samples.append(core_w)
    busy_samples.append(busy_pct)
    wake_mhz_samples.append(wake_mhz)
    eff_mhz_samples.append(eff_mhz)
    if pkg_c is not None:
        pkg_c_samples.append(pkg_c)
    if nvme_c is not None:
        nvme_c_samples.append(nvme_c)

    if not quiet:
        el_s = f"{int(round(now_t - t_start))}s"
        pw_s = f"{pkg_w:.2f}" if pkg_w is not None else "n/a"
        cw_s = f"{core_w:.2f}" if core_w is not None else "n/a"
        bp_s = f"{busy_pct:.1f}%"
        wm_s = f"{wake_mhz:.0f}"
        em_s = f"{eff_mhz:.0f}"
        pc_s = f"{pkg_c:.1f}" if pkg_c is not None else "n/a"
        nc_s = f"{nvme_c:.1f}" if nvme_c is not None else "n/a"
        in_s = f"{intr_s:.0f}"
        print(f"{el_s:<8} {pw_s:<8} {cw_s:<8} {bp_s:<7} {wm_s:<8} {em_s:<8} {pc_s:<7} {nc_s:<8} {in_s:<8}", flush=True)

    prev_t = now_t
    prev_pkg_uj = now_pkg_uj
    prev_core_uj = now_core_uj
    prev_busy, prev_iow, prev_tot, prev_intr, prev_ctxt = now_busy, now_iow, now_tot, now_intr, now_ctxt

t_total = max(0.001, prev_t - t_start)
n_samples = len(busy_samples)
if n_samples == 0:
    print("\n[!] Sampling interrupted before first interval completed.")
    sys.exit(0)

end_thr = read_int(throttle_path)
thr_delta = (end_thr - start_thr) if (start_thr is not None and end_thr is not None) else None
load_avg = " ".join((read_text("/proc/loadavg") or "n/a").split()[:3])

print(f"\n=== Summary ({host} — {t_total:.1f}s, {n_samples} samples @ {interval}s) ===")
if has_rapl and pkg_watts_samples:
    total_j = total_pkg_uj / 1e6
    mean_w = total_j / t_total
    wh = total_j / 3600.0
    kwh_day = (mean_w * 24.0) / 1000.0
    kwh_30d = kwh_day * 30.0
    sub_str = ""
    if core_uj_path and core_watts_samples:
        mean_cw = (total_core_uj / 1e6) / t_total
        uncore_w = max(0.0, mean_w - mean_cw)
        sub_str = f" [cores: {mean_cw:.2f} W | uncore/pkg: {uncore_w:.2f} W]"
    print(f"Pkg Power:    mean {mean_w:.2f} W (min {min(pkg_watts_samples):.2f} / max {max(pkg_watts_samples):.2f} W){sub_str}")
    print(f"Total Energy: {total_j:.1f} J ({wh:.4f} Wh) -> ~{kwh_day:.2f} kWh/day (~{kwh_30d:.1f} kWh/30d)")

mean_busy = 100.0 * total_busy_ticks / max(1, total_all_ticks)
mean_iow = 100.0 * total_iow_ticks / max(1, total_all_ticks)
mean_wake = sum(wake_mhz_samples) / n_samples
mean_eff = sum(eff_mhz_samples) / n_samples
print(f"Clocks:       waking avg {mean_wake:.0f} MHz (min {min(wake_mhz_samples):.0f} / max {max(wake_mhz_samples):.0f}) | effective avg {mean_eff:.0f} MHz")
print(f"CPU Activity: busy avg {mean_busy:.1f}% (min {min(busy_samples):.1f}% / max {max(busy_samples):.1f}% | iowait {mean_iow:.1f}%)")
print(f"System Rate:  {total_intr / t_total:.0f} intr/s | {total_ctxt / t_total:.0f} ctx/s | loadavg: {load_avg}")

if pkg_c_samples:
    c_extra = f" | peak core {peak_core_c:.0f}°C" if peak_core_c is not None else ""
    print(f"CPU Temp:     avg {sum(pkg_c_samples)/len(pkg_c_samples):.1f}°C (min {min(pkg_c_samples):.1f}°C / max {max(pkg_c_samples):.1f}°C{c_extra})")
if nvme_c_samples:
    print(f"NVMe Temp:    avg {sum(nvme_c_samples)/len(nvme_c_samples):.1f}°C (max {max(nvme_c_samples):.1f}°C)")
if thr_delta is not None:
    print(f"Throttling:   {thr_delta} package thermal throttle events")
PY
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

if [[ "$MODE" == "sample" ]]; then
    run_sample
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
