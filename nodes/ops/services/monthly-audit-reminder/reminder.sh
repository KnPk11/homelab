#!/usr/bin/env bash
# Monthly Homelab Watch nudge. No SSH, no God Mode, no model.
set -euo pipefail
ENV_FILE="${TELEGRAM_ENV:-/etc/ssh/telegram.env}"
[[ -s "$ENV_FILE" ]] || ENV_FILE=/srv/homelab-watch/telegram.env
STAMP="${REMINDER_STAMP:-/var/lib/monthly-audit/last-reminder}"

DRY_RUN=0
FORCE=0
[[ "${1:-}" == "--dry-run" ]] && DRY_RUN=1
[[ "${1:-}" == "--force" ]] && FORCE=1

depth=light
case $(date +%m) in 01|04|07|10) depth=deep ;; esac
text="📋 Homelab audit due ($depth)
Resolve weekly RED findings first. Review disk alerts with homelab-cleanup.
On ai-tools, check homelab-audit status and unlock SSH for fresh collection.
  homelab-audit collect --$depth --lock
Ask your agent to run homelab-audit on the saved snapshot and compare the previous report.
Preview optional delivery with homelab-audit notify --latest --dry-run."

if [[ "$DRY_RUN" -eq 1 ]]; then
  printf '%s\n' "$text"
  exit 0
fi

if [[ "$FORCE" -ne 1 && -f "$STAMP" ]]; then
  if [[ $(date -r "$STAMP" +%Y-%m) == "$(date +%Y-%m)" ]]; then
    echo "Reminder already sent this month"
    exit 0
  fi
fi

# shellcheck source=/dev/null
set -a
[[ -r "$ENV_FILE" ]] && . "$ENV_FILE"
set +a
token="${BOT_TOKEN:-${TELEGRAM_BOT_TOKEN:-}}"
chat="${CHAT_ID:-${TELEGRAM_CHAT_ID:-}}"
if [[ -z "$token" || -z "$chat" ]]; then
  echo "monthly-audit-reminder: missing telegram env" >&2
  exit 1
fi
python3 - "$token" "$chat" "$text" <<'PY'
import sys, urllib.parse, urllib.request
token, chat, text = sys.argv[1], sys.argv[2], sys.argv[3]
body = urllib.parse.urlencode({"chat_id": chat, "text": text}).encode()
urllib.request.urlopen(
    urllib.request.Request(
        f"https://api.telegram.org/bot{token}/sendMessage",
        data=body,
        method="POST",
    ),
    timeout=8,
).read()
PY
mkdir -p "$(dirname "$STAMP")"
date +%s >"$STAMP"
chmod 600 "$STAMP"
echo "monthly-audit-reminder: sent"
