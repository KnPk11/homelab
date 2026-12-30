#!/usr/bin/env bash
# =============================================================================
# rollout.sh — web-compromise-watch on hosts that serve HTTP
#
# Default set is not all of inventory.yml — only boxes with a public/lab web
# surface. Override: --hosts a,b,c
# =============================================================================
set -euo pipefail
SCRIPT_DIR="$(dirname "$(readlink -f "$0")")"
REPO="$(cd "$SCRIPT_DIR/../../.." && pwd)"
SSH_CFG="${SSH_CFG:-$REPO/shared/ssh/config}"
source "$REPO/shared/scripts/repo-path.sh"
DEFAULT_HOSTS=(reverse-proxy docker-services docker-critical docker-data lab-vm scratch-pc)

HOSTS=("${DEFAULT_HOSTS[@]}")
if [[ "${1:-}" == "--hosts" ]]; then
  IFS=',' read -r -a HOSTS <<< "${2:-}"
fi

echo "Rollout web-compromise-watch → ${HOSTS[*]}"
fail=0
this="$(hostname -s 2>/dev/null || true)"
for h in "${HOSTS[@]}"; do
  REMOTE_DEPLOY="$(repo_path_for_node "$h")/shared/observability/web-compromise-watch/deploy.sh"
  echo "----- $h -----"
  if [[ "$h" == "ai-tools" || "$h" == "$this" ]]; then
    if ! "$SCRIPT_DIR/deploy.sh"; then
      echo "FAIL $h (local)"
      fail=$((fail + 1))
    fi
    continue
  fi
  prefix=""
  if [[ "$h" == docker-critical || "$h" == docker-data ]]; then
    prefix="sudo -n "
  fi
  if ssh -F "$SSH_CFG" -o BatchMode=yes -o ConnectTimeout=8 "$h" "test -x $REMOTE_DEPLOY && ${prefix}$REMOTE_DEPLOY"; then
    echo "OK $h"
  else
    echo "FAIL $h"
    fail=$((fail + 1))
  fi
done
if [[ "$fail" -ne 0 ]]; then
  echo "Finished with $fail failure(s)"
  exit 1
fi
echo "Finished OK"
