"""Check root space every five minutes. Persist only acknowledged alerts."""
import json
import os
from pathlib import Path
import time
from urllib.parse import urlencode
from urllib.request import urlopen

STATE = Path("/var/lib/docker-critical-disk/state.json")
GIB = 1024**3


def evaluate(used, free, now, previous):
    history = [p for p in previous.get("history", []) if now - 3600 <= p[0] <= now]
    loss = max((f - free for _, f in history), default=0)
    level = 3 if used >= 92 or free < 4 else 2 if used >= 85 or loss >= 5 else 1 if used >= 75 else 0
    old = previous.get("level", 0)
    if old and not level and used >= 70:
        level = 1
    last = previous.get("last", 0)
    repeat = {2: 86400, 3: 3600}.get(level)
    send = level > old or (old and not level) or (repeat and now - last >= repeat)
    history.append([now, free])
    state = dict(level=level, last=now if send else last, history=history)
    if not send:
        return state, None
    colour, label = [("🟢", "Recovered"), ("🟡", "Warning"),
                     ("🟠", "High"), ("🔴", "Critical")][level]
    message = (f"{colour} <b>{label} · Disk usage</b>\n"
               f"<code>docker-critical</code> · <code>/</code>\n"
               f"<b>{used:.1f}% used</b> · {free:.1f} GiB available")
    if loss >= 5:
        message += f"\n<b>{loss:.1f} GiB</b> consumed in the past hour"
    return state, message


def notify(message):
    token = os.getenv("BOT_TOKEN") or os.environ["TELEGRAM_BOT_TOKEN"]
    chat = os.getenv("CHAT_ID") or os.environ["TELEGRAM_CHAT_ID"]
    data = urlencode({"chat_id": chat, "text": message, "parse_mode": "HTML"}).encode()
    try:
        with urlopen(f"https://api.telegram.org/bot{token}/sendMessage", data, timeout=15) as response:
            if not json.load(response).get("ok"):
                raise ValueError()
    except Exception:
        raise SystemExit("Telegram delivery failed. Will retry on the next check.") from None


if __name__ == "__main__":
    fs = os.statvfs("/")
    used = 100 * (1 - fs.f_bfree / fs.f_blocks)
    previous = json.loads(STATE.read_text()) if STATE.exists() else {}
    state, message = evaluate(used, fs.f_bavail * fs.f_frsize / GIB, int(time.time()), previous)
    if message:
        notify(message)
    tmp = STATE.with_suffix(".tmp")
    tmp.write_text(json.dumps(state))
    tmp.replace(STATE)
