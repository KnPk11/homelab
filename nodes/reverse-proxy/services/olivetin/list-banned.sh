#!/usr/bin/env bash
# =============================================================================
# list-banned.sh
#
# Display IPs currently shown on the 24h banned-IPs widget, active CrowdSec
# decisions, and active Fail2Ban bans.
# =============================================================================
set -euo pipefail

echo "=== Public Widget (Rolling 24h) ==="
/usr/bin/python3 - <<'PY'
import json
from datetime import datetime, timedelta, timezone
from pathlib import Path

history = Path("/srv/fail2ban-monitor/banned-history.jsonl")
if not history.exists():
    print("(no history file)")
else:
    cutoff = datetime.now(timezone.utc) - timedelta(hours=24)
    by_ip = {}
    for line in history.read_text(encoding="utf-8", errors="ignore").splitlines():
        line = line.strip()
        if not line:
            continue
        try:
            item = json.loads(line)
            ts = item.get("ts", "")
            dt = datetime.fromisoformat(ts.replace("Z", "+00:00"))
        except Exception:
            continue
        if dt < cutoff:
            continue
        ip = item.get("ip", "")
        if not ip:
            continue
        prev = by_ip.get(ip)
        if prev is None or dt > prev[0]:
            by_ip[ip] = (dt, item.get("source", "?"), item.get("jail", ""))
    if not by_ip:
        print("No IPs currently shown on the widget.")
    else:
        for ip, (dt, src, jail) in sorted(by_ip.items(), key=lambda kv: kv[1][0], reverse=True):
            print(f"{dt.astimezone().strftime('%Y-%m-%d %H:%M:%S')}  {ip:<18}  [{src}] {jail}")
PY

echo ""
echo "=== CrowdSec Active Decisions ==="
cscli decisions list -o human || true

echo ""
echo "=== Fail2Ban Active Bans ==="
fail2ban-client banned || true
