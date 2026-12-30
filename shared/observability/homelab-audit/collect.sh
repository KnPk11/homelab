#!/usr/bin/env bash
set -euo pipefail
umask 077
SNAP=${1:?snapshot directory}
DEPTH=${2:?depth}
DO_LOCK=${3:-0}
[[ -r /etc/default/monthly-audit ]] && . /etc/default/monthly-audit
REPO="${REPO:-/opt/dev/homelab_repo}"
SSH_CFG="${SSH_CFG:-$REPO/shared/ssh/config}"
LIGHT_HOSTS=(
  pve1 pve2 docker-services nas lab-vm reverse-proxy dns
  pulse vpns pbs k8s scratch-pc syslog ops
)
LYNIS_HOSTS=(
  docker-services nas lab-vm reverse-proxy ai-tools dns
  pulse vpns pbs k8s scratch-pc syslog ops
)

# shellcheck source=/dev/null
[[ -f "$HOME/.ssh/ai-key-agent.sh" ]] && source "$HOME/.ssh/ai-key-agent.sh"

ssh_cmd() {
  ssh -F "$SSH_CFG" -o BatchMode=yes -o ConnectTimeout=8 -o IdentitiesOnly=yes "$@"
}

need_unlock() {
  if ! ssh_cmd pve1 'hostname' >/dev/null 2>&1; then
    echo "homelab-audit: God Mode not usable. Run: ai-key-unlock && source ~/.ssh/ai-key-agent.sh" >&2
    exit 1
  fi
}

log() { echo "homelab-audit: $*"; }

remote() {
  local host="$1" out="$2" rc=0
  shift 2
  ssh_cmd "$host" "$@" >"$out" 2>&1 || rc=$?
  if [[ "$rc" -eq 255 ]]; then
    echo "SSH_FAIL $host (no connection)" >>"$out"
    return 1
  fi
  if (( rc != 0 )); then
    echo "INCOMPLETE $host exit $rc" >>"$out"
    return 1
  fi
  return 0
}

need_unlock
if [[ "$DO_LOCK" == 1 ]]; then
  trap 'ai-key-lock || echo "Check key status manually" >&2' EXIT
fi
log "snapshot $DEPTH → $SNAP"

{
  echo "=== mode $DEPTH ==="
  date -u
  command -v ai-key-status >/dev/null && ai-key-status || true
  command -v sops-key-status >/dev/null && sops-key-status || true
} >"$SNAP/00-keys-status.txt"

# local ai-tools
{
  echo "=== OS ai-tools ==="
  hostname -s
  test -f /var/run/reboot-required && echo REBOOT_REQUIRED || echo reboot_not_flagged
  command -v needrestart >/dev/null && needrestart -b 2>/dev/null | grep NEEDRESTART-KSTA || true
  apt-get -s upgrade 2>/dev/null | tail -n 12 || true
} >"$SNAP/host-ai-tools.txt"

for h in "${LIGHT_HOSTS[@]}"; do
  log "light $h"
  remote "$h" "$SNAP/host-$h.txt" bash -s <<'EOS' || true
echo "=== OS $(hostname -s) ==="
test -f /var/run/reboot-required && echo REBOOT_REQUIRED || echo reboot_not_flagged
command -v needrestart >/dev/null && needrestart -b 2>/dev/null | grep NEEDRESTART-KSTA || true
if command -v pveversion >/dev/null; then pveversion -v 2>/dev/null | head -n 8; fi
apt-get -s upgrade 2>/dev/null | tail -n 12 || true
echo "=== native ==="
for u in caddy crowdsec fail2ban OliveTin adguardhome openclaw hermes-gateway pulse smbd; do
  systemctl is-active "$u" >/dev/null 2>&1 && echo "$u: $(systemctl is-active "$u")"
done
exit 0
EOS
done

log "crowdsec + caddy reverse-proxy"
remote reverse-proxy "$SNAP/crowdsec-caddy.txt" bash -s <<'EOS' || true
echo "=== crowdsec ==="
systemctl is-active crowdsec
cscli bouncers list 2>/dev/null || true
cscli machines list 2>/dev/null || true
cscli decisions list -l 15 2>/dev/null || true
echo "=== caddy ==="
systemctl is-active caddy
caddy validate --config /etc/caddy/Caddyfile 2>&1 | tail -n 20 || true
echo "=== site blocks (names only) ==="
grep -E '^[A-Za-z0-9.*_-]+ \{' /etc/caddy/Caddyfile 2>/dev/null | head -n 80 || true
EOS

log "docker-services images + secret perms (modes only)"
remote docker-services "$SNAP/docker-images.txt" bash -s <<'EOS' || true
echo "=== docker ps ==="
docker ps --format '{{.Names}} {{.Image}} {{.Status}}' 2>/dev/null | head -n 80
echo "=== Image pin review (running containers) ==="
if ids=$(docker ps -q) && [[ -n "$ids" ]]; then
  if refs=$(docker inspect --type container --format '{{.Name}} {{.Config.Image}}' $ids); then
    while read -r name ref; do
      [[ $ref =~ @sha256:[0-9a-f]{64}$ ]] && continue
      leaf=${ref##*/}
      tag=${leaf##*:}
      if [[ $name == /anytype-sync-logic-netcheck-1 && $ref == ghcr.io/anyproto/any-sync-tools:latest ]]; then
        echo "UPSTREAM $name $ref"
      elif [[ $tag =~ ^[0-9]{6,8}$ && $leaf == *:* ]]; then
        continue
      elif [[ $leaf != *:* || $tag =~ ^(latest|stable|edge|nightly|main|master|dev|beta)(-|$) || $tag =~ ^v?[0-9]+([.][0-9]+)?(-[a-zA-Z].*)?$ ]]; then
        echo "REVIEW $name $ref"
      fi
    done <<< "$refs"
  else
    echo "INCOMPLETE container inspection failed"
  fi
else
  echo "INCOMPLETE no running containers returned or Docker unavailable"
fi
echo "=== secret file modes (no contents) ==="
find /srv -maxdepth 3 \( -name '*.env' -o -name '*.secret' -o -name '*.pwd' \) \
  -printf '%m %u:%g %p\n' 2>/dev/null | head -n 50
EOS

log "mikrotik dstnat + resource (svc_backup job key; God Mode router is not used here)"
remote mikrotik-backup "$SNAP/mikrotik.txt" \
  '/system resource print; /system package update print; /ip service print; /ip firewall nat print where chain=dstnat' || true

# Pull latest RouterOS configuration from Gitea
MIKROTIK_REPO="/opt/dev/secrets_vault/mikrotik-config"
if [[ -d "$MIKROTIK_REPO/.git" ]]; then
  log "pulling mikrotik-config from Gitea"
  git -C "$MIKROTIK_REPO" pull --ff-only --quiet || echo "INCOMPLETE router sync failed" >"$SNAP/router-sync.txt"

  {
    echo "=== Latest RouterOS Commits ==="
    git -C "$MIKROTIK_REPO" log -5 --format="%h %ad" --date=short
    git -C "$MIKROTIK_REPO" log -1 --format= --numstat -- mikrotik-config.rsc
  } >"$SNAP/mikrotik-diff.txt"
else
  echo "INCOMPLETE router history unavailable" >"$SNAP/mikrotik-diff.txt"
fi

for h in ai-tools "${LIGHT_HOSTS[@]}"; do
  [[ "$h" == syslog ]] && continue
  if [[ "$h" == ai-tools ]]; then
    cat /var/lib/weekly-sweep/latest >"$SNAP/weekly-$h.txt" 2>/dev/null ||
      echo "INCOMPLETE no sweep" >"$SNAP/weekly-$h.txt"
  else
    remote "$h" "$SNAP/weekly-$h.txt" 'cat /var/lib/weekly-sweep/latest' || true
  fi
done
remote pve1 "$SNAP/backups.txt" 'pvesh get /cluster/backup --output-format json | python3 -c "import json,sys; print([(j.get(\"id\"),j.get(\"enabled\")) for j in json.load(sys.stdin)])"' || true
remote pbs "$SNAP/backup-ages.txt" 'find /mnt/datastore/pbs/ct /mnt/datastore/pbs/vm -mindepth 2 -maxdepth 2 -type d -printf "%p\n"' || true

log "git hygiene (names only)"
{
  echo "=== git status (homelab_repo) ==="
  git -C "$REPO" status --porcelain | sed -n "1,40p"
  echo "=== tracked paths matching env/secret (names) ==="
  git -C "$REPO" ls-files | grep -Ei '\.(env|secret|pwd)$|credentials' | head -n 40 || true
} >"$SNAP/git-hygiene.txt"

if [[ "$DEPTH" == deep ]]; then
  for h in "${LYNIS_HOSTS[@]}"; do
    log "lynis $h"
    if [[ "$h" == "ai-tools" ]]; then
      if command -v lynis >/dev/null; then
        if ! lynis audit system --quick --no-log >/dev/null 2>&1; then
          echo "INCOMPLETE Lynis failed" >"$SNAP/lynis-$h.txt"
          continue
        fi
        grep -E 'warning|suggestion' /var/log/lynis-report.dat 2>/dev/null | tail -n 80 \
          >"$SNAP/lynis-$h.txt" || echo "no lynis-report.dat" >"$SNAP/lynis-$h.txt"
      else
        echo "lynis not installed" >"$SNAP/lynis-$h.txt"
      fi
      continue
    fi
    remote "$h" "$SNAP/lynis-$h.txt" bash -s <<'EOS' || true
if ! command -v lynis >/dev/null; then echo "lynis not installed"; exit 0; fi
lynis audit system --quick --no-log >/dev/null || exit 1
grep -E 'warning|suggestion' /var/log/lynis-report.dat 2>/dev/null | tail -n 80 || echo "no report"
EOS
  done
  log "docker bench"
  remote docker-services "$SNAP/docker-bench.txt" bash -s <<'EOS' || true
dir=""
for d in /opt/dev/docker-bench-security "$HOME/docker-bench-security"; do
  [[ -x "$d/docker-bench-security.sh" ]] && dir=$d && break
done
if [[ -z "$dir" ]]; then echo "docker-bench-security not found"; exit 0; fi
cd "$dir" || exit 1
set -o pipefail
sh docker-bench-security.sh 2>/dev/null | grep -E '\[WARN\]|\[FAIL\]|\[INFO\] Score' | tail -n 120
EOS
fi

log "snapshot complete"
