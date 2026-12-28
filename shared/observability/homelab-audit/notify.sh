#!/usr/bin/env bash
set -euo pipefail
[[ -r /etc/default/monthly-audit ]] && source /etc/default/monthly-audit
env_file="${TELEGRAM_ENV:-/etc/ssh/telegram.env}"
[[ -s "$env_file" ]] || env_file=/srv/homelab-watch/telegram.env
set -a
source "$env_file"
set +a
python3 - "$1" <<'PY'
import os, sys, urllib.parse, urllib.request
token = os.getenv("BOT_TOKEN") or os.getenv("TELEGRAM_BOT_TOKEN")
chat = os.getenv("CHAT_ID") or os.getenv("TELEGRAM_CHAT_ID")
if not token or not chat:
    sys.exit("Telegram configuration missing")
body = urllib.parse.urlencode(dict(chat_id=chat, text=sys.argv[1], parse_mode="HTML")).encode()
try:
    urllib.request.urlopen(f"https://api.telegram.org/bot{token}/sendMessage", body, timeout=15).close()
except OSError:
    sys.exit("Delivery uncertain. Check Homelab Watch before retrying.")
PY
