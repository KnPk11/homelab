"""Scan changed regular files on verified read-only sources, without following symlinks."""
import os
from pathlib import Path
import stat
import subprocess
import sys
import tempfile
import time

NAS = Path("/mnt/nas")
LIMIT_MIB = 600
TARGETS = {
    "Shared": (NAS / "Shared", NAS, "192.168.50.90:/files", 2),
    "Downloads": (NAS / "Downloads", NAS, "192.168.50.90:/files", 27),
    "Copyparty": (Path("/mnt/copyparty"), Path("/mnt/copyparty"), "scan-reader@192.168.50.116:/uploads", 2),
}


def health():
    now = time.time()
    stale = []
    for name, (_, _, _, hours) in TARGETS.items():
        stamp = Path(f"/var/lib/file-scan-{name}/last-success")
        if not stamp.exists() or now - stamp.stat().st_mtime > hours * 3600:
            stale.append(name)
    if not any(now - f.stat().st_mtime < 72 * 3600
               for f in Path("/var/lib/clamav").glob("daily.c[lv]d")):
        stale.append("signatures")
    if stale:
        sys.exit(f"Overdue: {', '.join(stale)}")


def check_mount(root, mount, source):
    # Open the directory to trigger systemd automount even at the export root.
    with os.scandir(root):
        pass
    if not stat.S_ISDIR(root.lstat().st_mode):
        raise RuntimeError(f"Invalid scan directory {root}")
    subprocess.run(["findmnt", "--noheadings", "--output", "SOURCE", "--mountpoint", str(mount),
                    "--types", "fuse.sshfs" if root == TARGETS["Copyparty"][0] else "nfs4", "--source", source], check=True)


def raise_error(error):
    raise error


def scan(name):
    root, mount, source, _ = TARGETS[name]
    check_mount(root, mount, source)
    state = Path(os.environ["STATE_DIRECTORY"]) / "last-success"
    started = time.time_ns()
    previous = state.stat().st_mtime_ns if state.exists() else 0
    count = skipped = 0
    with tempfile.NamedTemporaryFile() as manifest:
        for directory, dirs, files in os.walk(root, onerror=raise_error):
            if Path(directory) == NAS / "Downloads/MeTube" and ".metube" in dirs:
                dirs.remove(".metube")
            for filename in files:
                path = Path(directory) / filename
                info = path.lstat()
                if not stat.S_ISREG(info.st_mode) or not info.st_size:
                    continue
                if previous <= started and max(info.st_ctime_ns, info.st_mtime_ns) < previous:
                    continue
                if info.st_size > LIMIT_MIB * 1024**2:
                    print(f"Skipped oversized file {path!r}")
                    skipped += 1
                    continue
                if any(char in str(path) for char in "\r\n"):
                    raise ValueError(f"Unsafe file-list entry {path!r}")
                manifest.write(os.fsencode(path) + b"\n")
                count += 1
        print(f"{name}: selected {count}, oversized {skipped}", flush=True)
        if count:
            manifest.flush()
            result = subprocess.run([
                "clamscan", "--infected", "--follow-file-symlinks=0",
                "--follow-dir-symlinks=0", f"--max-filesize={LIMIT_MIB}M",
                "--max-scansize=1024M", "--alert-exceeds-max=yes",
                f"--file-list={manifest.name}",
            ])
            if result.returncode:
                sys.exit(result.returncode)
    check_mount(root, mount, source)
    pending = state.with_suffix(".pending")
    pending.touch()
    os.utime(pending, ns=(started, started))
    pending.replace(state)


if __name__ == "__main__":
    if sys.argv[1] == "health":
        health()
        sys.exit(0)
    if sys.argv[1] not in TARGETS:
        sys.exit("Unknown scan target")
    scan(sys.argv[1])
