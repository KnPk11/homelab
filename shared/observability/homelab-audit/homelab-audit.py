#!/usr/bin/env python3
"""Collect private audit evidence and publish reviewed findings."""
import argparse
import datetime as dt
import fcntl
from html import escape
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

ROOT = Path(os.environ.get("HOMELAB_AUDIT_ROOT", "/var/lib/homelab-audit"))
HERE = Path(__file__).resolve().parent
SNAPS = ROOT / "snapshots"
REPORTS = ROOT / "reports"
BUCKETS = ("fix_now", "track", "needs_baseline_update", "accepted")
STAMP = re.compile(r"\d{8}T\d{12}Z")


def require(ok, message):
    if not ok:
        raise SystemExit(message)


def read(path):
    return json.loads(path.read_text())


def write(path, data):
    path.write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n")


def ids(folder):
    return sorted(p.name for p in folder.iterdir() if STAMP.fullmatch(p.name) and p.is_dir())


def collect(args):
    now = dt.datetime.now(dt.timezone.utc)
    key = now.strftime("%Y%m%dT%H%M%S%fZ")
    with tempfile.TemporaryDirectory(dir=ROOT) as temp:
        stage = Path(temp) / "snapshot"
        stage.mkdir()
        subprocess.run(["bash", HERE / "collect.sh", stage, args.depth,
                        "1" if args.lock else "0"], check=True)
        hosts = sorted(stage.glob("host-*.txt"))
        require(hosts, "No host records collected")
        gaps = []
        sweep = {}
        for file in sorted(stage.glob("*.txt")):
            data = file.read_text(errors="replace")
            if not data.strip() or re.search(r"SSH_FAIL|INCOMPLETE|not installed|not found|no lynis-report", data):
                gaps.append(file.name)
            if file.name.startswith("weekly-"):
                host = file.stem[7:]
                lines = data.splitlines()
                status = "unknown"
                if lines and lines[0].isdigit():
                    age = now.timestamp() - int(lines[0])
                    if -300 <= age <= 8 * 86400:
                        if "red" in lines:
                            status = "red"
                        elif "amber" in lines:
                            status = "amber"
                        elif lines[1:] == ["green"]:
                            status = "green"
                sweep[host] = status
                if status == "unknown" and file.name not in gaps:
                    gaps.append(file.name)
        write(stage / "manifest.json", dict(snapshot=key, mode=args.depth,
              started=now.isoformat(), files=sorted(p.name for p in stage.iterdir())))
        write(stage / "summary.json", dict(weekly=sweep, incomplete=gaps))
        stage.rename(SNAPS / key)
        link = Path(temp) / "latest"
        link.symlink_to(Path("snapshots") / key)
        link.replace(ROOT / "latest")
    print(SNAPS / key)


def findings(key):
    return read(REPORTS / key / "digest.json")["findings"]


def review(key, source):
    require(not (REPORTS / key).exists(), "Already reviewed. Use report --latest to read.")
    require(not ids(REPORTS) or key > ids(REPORTS)[-1], "Review snapshots in chronological order")
    rows = read(source)
    require(isinstance(rows, list), "Expected an array of findings")
    previous = {}
    for prior in ids(REPORTS):
        for row in findings(prior):
            previous[row["id"]] = row
    exceptions = ROOT / "exceptions.json"
    rules = read(exceptions) if exceptions.exists() else {}
    require(isinstance(rules, dict), "Invalid exceptions file")
    current = {}
    for item in rows:
        require(isinstance(item, dict) and set(item) == {"id", "fact", "bucket"}, "Expected id, fact and bucket")
        name, fact, bucket = item["id"], item["fact"], item["bucket"]
        require(isinstance(name, str) and re.fullmatch(r"[a-z0-9-]+/[a-z0-9._-]+", name), "Use host/check IDs")
        require(name not in current and isinstance(fact, str) and fact.strip(), "Duplicate ID or empty fact")
        require(bucket in (*BUCKETS, "resolved"), "Unknown bucket")
        old = previous.get(name)
        if bucket == "resolved":
            require(old and old["bucket"] != "resolved", "Resolution needs an open finding")
        if bucket == "accepted":
            rule = rules.get(name, {})
            require(rule.get("reason", "").strip(), "Missing approved exception for " + name)
            if rule.get("review"):
                require(dt.date.fromisoformat(rule["review"]) > dt.date.today(), "Exception due for review " + name)
            item["exception"] = rule
        item["first_seen"] = old["first_seen"] if old else key
        item["trend"] = "new"
        if old:
            item["trend"] = "recurring"
            if old["bucket"] == "resolved":
                item["trend"] = "regression"
            elif bucket != old["bucket"]:
                item["trend"] = "resolved" if bucket == "resolved" else "changed"
        current[name] = item
    for name, old in previous.items():
        if name not in current and old["bucket"] != "resolved":
            row = dict(old, trend="unverified")
            if row["bucket"] == "accepted":
                row.pop("exception", None)
                row["bucket"] = "track"
            current[name] = row
    summary = read(SNAPS / key / "summary.json")
    lines = ["# Audit " + key, "", "Coverage gaps: " + (", ".join(summary["incomplete"]) or "none flagged"),
             "Weekly sweep: " + json.dumps(summary["weekly"], sort_keys=True)]
    for bucket in (*BUCKETS, "resolved"):
        lines.extend(["", "## " + bucket.replace("_", " ").upper(), ""])
        for row in current.values():
            if row["bucket"] == bucket:
                lines.append("- {id} ({trend}, first {first_seen}) — {fact}".format(**row))
                if row.get("exception"):
                    lines.append("  " + json.dumps(row["exception"], ensure_ascii=False))
    with tempfile.TemporaryDirectory(dir=ROOT) as temp:
        target = Path(temp) / "report"
        target.mkdir()
        write(target / "digest.json", dict(snapshot=key, findings=list(current.values()), **summary))
        (target / "report.md").write_text("\n".join(lines) + "\n")
        target.rename(REPORTS / key)


def run():
    parser = argparse.ArgumentParser(prog="homelab-audit")
    commands = parser.add_subparsers(dest="action", required=True)
    collector = commands.add_parser("collect")
    depth = collector.add_mutually_exclusive_group(required=True)
    for mode in ("light", "deep"):
        depth.add_argument("--" + mode, dest="depth", action="store_const", const=mode)
    collector.add_argument("--lock", action="store_true")
    for action in ("history", "status", "compare", "report", "notify", "retention"):
        command = commands.add_parser(action)
        if action in ("report", "notify", "compare"):
            selection = command.add_mutually_exclusive_group()
            selection.add_argument("--latest", action="store_true")
            selection.add_argument("--snapshot")
        if action == "report":
            command.add_argument("--input", type=Path)
        if action == "notify":
            command.add_argument("--dry-run", action="store_true")
        if action == "retention":
            command.add_argument("--keep", type=int, required=True)
            command.add_argument("--apply", action="store_true")
    args = parser.parse_args()
    os.umask(0o077)
    ROOT.mkdir(parents=True, exist_ok=True)
    require(ROOT.stat().st_mode & 0o077 == 0, "Audit root must be private (mode 700)")
    for folder in (SNAPS, REPORTS):
        folder.mkdir(exist_ok=True)
    lock = (ROOT / ".lock").open("a")
    fcntl.flock(lock, fcntl.LOCK_EX)
    if args.action == "collect":
        return collect(args)
    snapshots = ids(SNAPS)
    reports = ids(REPORTS)
    if args.action == "history":
        for key in sorted(set(snapshots + reports)):
            print(key, read(SNAPS / key / "manifest.json")["mode"] if key in snapshots else "archived",
                  "reviewed" if key in reports else "pending")
        return
    if args.action == "retention":
        require(args.keep > 0, "Keep at least one snapshot")
        for key in snapshots[:-args.keep]:
            if key in reports:
                print("remove" if args.apply else "eligible", key)
                if args.apply:
                    shutil.rmtree(SNAPS / key)
        return
    if args.action == "status":
        print("Last report", reports[-1] if reports else "none")
        if reports:
            print("Outstanding", sum(row["bucket"] not in ("resolved", "accepted")
                                     for row in findings(reports[-1])))
        if snapshots:
            print("Latest snapshot", snapshots[-1], read(SNAPS / snapshots[-1] / "summary.json"))
        return
    key = args.snapshot or (snapshots[-1] if snapshots else None)
    require(key in snapshots or key in reports, "Snapshot unavailable")
    if args.action == "report" and args.input:
        require(key in snapshots, "Evidence unavailable")
        review(key, args.input)
    require(key in ids(REPORTS), "Snapshot awaiting review")
    if args.action == "report":
        print((REPORTS / key / "report.md").read_text())
    elif args.action == "compare":
        earlier = [k for k in reports if k < key]
        print(earlier[-1] if earlier else "initial", "->", key)
        for row in findings(key):
            print(row["id"], row["trend"], row["bucket"], row["first_seen"])
    else:
        rows = findings(key)
        digest = ["<b>Homelab audit · Findings</b>", f"<code>{escape(key)}</code>", ""]
        for bucket in BUCKETS:
            count = sum(r["bucket"] == bucket for r in rows)
            digest.append(f"<b>{count}</b> · {bucket.replace('_', ' ').capitalize()}")
        summary = read(REPORTS / key / "digest.json")
        digest.extend(["", "<b>Coverage</b>",
                       f"Incomplete files · {len(summary['incomplete'])}",
                       f"Weekly RED hosts · {list(summary['weekly'].values()).count('red')}"])
        message = "\n".join(digest)
        print(message)
        if not args.dry_run:
            subprocess.run(["bash", HERE / "notify.sh", message], check=True)


if __name__ == "__main__":
    try:
        run()
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        raise SystemExit(str(error))
