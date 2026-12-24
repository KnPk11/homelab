#!/usr/bin/env bash
# =============================================================================
# unban-ip.sh
#
# Immediately unban an IP from CrowdSec (decisions + alerts) and Fail2Ban, and
# scrub it from the public banned-IPs widget so it cannot be re-ingested from
# existing log files.
# =============================================================================
set -euo pipefail

IP="${1:-}"
if [[ -z "$IP" ]]; then
    echo "Usage: unban-ip.sh <IP>" >&2
    exit 2
fi

if [[ ! "$IP" =~ ^[0-9a-fA-F:.]+$ ]]; then
    echo "Error: invalid IP address format: $IP" >&2
    exit 2
fi

# NOTE: Do NOT run `cscli alerts delete` here — deleting the alert row
# cascade-purges the expired decision from CrowdSec's DB before bouncers poll
# /v1/decisions/stream, leaving the IP stuck in ipset and MikroTik.
# `fail2ban_bans.py --scrub` already prevents the alert from reappearing on the
# public banned-IPs widget.
echo "=== CrowdSec Decisions ==="
cscli decisions delete --ip "$IP" || true

echo ""
echo "=== Fail2Ban ==="
fail2ban-client unban "$IP" || true

echo ""
echo "=== Banned IPs Widget ==="
/usr/bin/python3 /srv/fail2ban-monitor/fail2ban_bans.py --scrub --ip "$IP"

echo ""
echo "Done: $IP has been unbanned and scrubbed from the widget."
echo "(Firewall and MikroTik bouncers clear the IP automatically within ~10–15 seconds.)"
