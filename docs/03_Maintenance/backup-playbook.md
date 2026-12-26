# Homelab Backup Playbook

> [!NOTE]
> #Backup #Maintenance #Kopia #Proxmox #PBS #MikroTik

## 📖 1. Description

Operator playbook for **backing up and restoring** the homelab, plus light cleanup that usually runs before or after a backup window. It covers:

| Layer                          | What                                          | Where it lives                              |
| :----------------------------- | :-------------------------------------------- | :------------------------------------------ |
| **Guests**                     | VMs/CTs                                       | Proxmox Backup Server & offline storage     |
| **App data (docker-services)** | `/srv`, `/data`, Docker volumes via **Kopia** (archived) | NAS & offline storage                       |
| **Media (NAS)**                | Large media libraries                         | Offline storage via SMB (excluded from PBS) |
| **Logs**                       | reverse-proxy `/mnt/logs`                     | Offline storage via SMB (excluded from PBS) |
| **Configs & secrets**          | Live `/srv` envs, keys, node configs          | On-demand scrape into `secrets_vault`       |
| **Router settings**            | MikroTik config                               | Automated export into `secrets_vault`       |
## ✅ 2. Pre-backup checklist

Daily **PBS** of Linux guests plus an offline **mirror of the `pbs-linux` datastore** (WinSCP to a backup storage) already cover most disaster recovery for disks and CT/VM state. Treat extra weekly app exports as optional, occasional backups. Do not triple-copy the same disk content every week in three formats.

| Manual habit                                      | Still needed?                    | Notes                                                                                   |
| :------------------------------------------------ | :------------------------------- | :-------------------------------------------------------------------------------------- |
| PBS datastore → Off-site disk                     | **Yes** (automate if possible)   | Second copy of guest images                                                             |
| **Vaultwarden** / **AnyType** app export          | **Yes, but rare** (e.g. monthly) | Portable re-import; PBS is image restore, not a clean app migrate                       |
| Pull whole `/opt/dev` (repos/notes) from ai-tools | **Usually no for DR**            | Covered if that guest is in PBS; prefer git remotes / Syncthing for a live Windows tree |
| Manual / SMB copy of `/mnt/logs`                  | Since PBS excludes `mp0`         | Enable Backup on the logs disk *or* keep optional SMB/offline sync (see §8)             |
| Quarterly restore drill                           | **Yes**                          | Restore one CT from PBS (or from the offline mirror) and boot it                        |

1. **Repository**: Commit and push untracked changes.
2. **App exports** (portable — useful as less frequent backups):
   - **Vaultwarden / Bitwarden**: encrypted JSON export, password-protected.
   - **AnyType**: File → Export Space → Any-Block / Protobuf (enable options you need).

## 🧹 3. Cleanup

### 3.1 fstrim (reclaim free space on thin disks)

**Check timer status** (run on Proxmox host and each VM):

```bash
systemctl is-enabled fstrim.timer
systemctl status fstrim.timer --no-pager
systemctl list-timers fstrim.timer --no-pager
```

**Enable if missing** (VMs / host only):

```bash
sudo systemctl enable --now fstrim.timer
```

**Run** (safe; can take a while on large disks):

```bash
sudo fstrim -av

# On Proxmox hosts: also trim running LXCs so thin LVM reclaims freed blocks
for ct in $(pct list | awk 'NR>1 && $2=="running" {print $1}'); do pct fstrim "$ct"; done
```

### 3.2 VS Code remote sessions

Automated via `shared/scripts/prune-vscode-server.sh` every 3 days at `03:00` across all homelab nodes except `nas` (OMV), keeping active + newest + 1 extra build (`--keep-extra 0` on `ops`). See [VS Code Server Prune](./vscode-server-prune.md) for deployment, cron setup, and manual dry-run/apply commands.

### 3.3 Docker clean-up

**Automated weekly prune (`docker-services`):**

A systemd timer (`docker-prune.timer`, weekly on Sunday at `03:30` ahead of the `04:20` PBS window) runs `nodes/docker-services/scripts/docker-prune.sh` to reclaim unused images and build cache older than 7 days (`until=168h`), followed by `fstrim` on `/mnt/appdata`:

```bash
# Check timer & last run
systemctl list-timers docker-prune.timer --no-pager
journalctl -u docker-prune.service -n 50 --no-pager

# Run manually on demand (or pass PRUNE_UNTIL=0s to clear everything unused)
sudo systemctl start docker-prune.service
```

> [!IMPORTANT]
> The automated script **never** prunes Docker volumes or stopped containers, so named volumes belonging to offline stacks remain protected.

**Manual / optional hygiene in Portainer (or CLI):**

- **Images** — automated weekly (`until=168h`). Note that dormant stacks whose custom images are built locally (e.g. Airflow) will need a local rebuild (`docker build`) if pruned while stopped.
- **Volumes** — **never** bulk-prune blindly; only remove named volumes you are sure are disposable, even if Portainer shows them as inactive because a stack is offline.
- **Test DBs** — drop large throwaway PostgreSQL (or similar) volumes manually when finished.

### 3.4 Nextcloud `occ` janitor (optional)

Run inside the Nextcloud app container:

```bash
# Orphaned previews
php occ preview:cleanup

# Deleted files and old file versions
php occ trashbin:cleanup --all-users
php occ versions:cleanup

# Remove a user (then remove leftover data dir if required)
php occ user:delete [OLD-USERNAME]
# sudo rm -rf /var/lib/docker/volumes/nextcloud_nextcloud_data/_data/data/[OLD-USERNAME]

# Truncate a runaway log (path may vary)
truncate -s 0 /path/to/nextcloud.log
```

### 3.5 Pre-upgrade snapshots & leftover upgrade dumps

Prefer a **Proxmox VM/LXC snapshot** (briefly stopping the service/DB or using maintenance mode / quiescing) over ad-hoc tarballs, `.bak` copies, or SQL dumps inside the guest — it covers ~95% of upgrade rollbacks without littering the guest filesystem.

- **Exceptions (~5%):** Take an in-guest logical DB dump only for major DB engine upgrades or risky schema migrations, and delete it once verified.
- **Automated pruning:** `shared/proxmox/proxmox-snapshot.sh` runs daily (`02:00`) on Proxmox hosts and automatically prunes any snapshot older than 14 days (prefix with `keep-` to pin one).
- **Not a backup:** Snapshots replace ad-hoc pre-upgrade guest dumps, not scheduled off-host PBS backups.

### 3.6 Fleet maintenance cleanup procedure (on-demand)

Repeatable playbook for periodic fleet-wide disk hygiene from `ai-tools` across all nodes in `inventory.yml`. Always unlock God Mode SSH (`ai-key-unlock && source ~/.ssh/ai-key-agent.sh`) and run a **read-only audit first** before deleting ad-hoc files.

1. **Audit & remove leftover upgrade backups and temp files**
   - Scan `/root`, `/home`, `/tmp`, `/var/tmp`, `/srv`, `/opt`, `/etc` (plus `/mnt/appdata` on `docker-services`) for stale `.bak*`, `.pre-*`, `.sql`, `.tar*`, `.tgz`, `.zip`, `.tmp`, `.swp`, and upgrade backup directories.
   - Known recurring spots to inspect:
     - `pulse`: `/opt/pulse/config-backups/pulse.backup.*` and `/etc/pulse.backup.*` (upgrade copies containing large `metrics.db` files).
     - `reverse-proxy`: `/srv/caddy/backups/` (old Caddy binaries and `Caddyfile.bak*`).
     - `docker-services`: `/srv/*/pre-upgrade*.sql`, `/srv/backups/`, stale `*.bak*`, and Nextcloud `updater-*` directories.
     - `lab-vm` & `scratch-pc`: `/root/*.tar.gz`, stale app logs, old `openclaw.json.bak*`, `copyparty.conf.bak*`, and `story-cards/backups/`.
     - `ai-tools`: inactive older versions under `~/.antigravity-hub-server/bin/` (verify the running version via `ps` first) and stray `/root/.bash_history-*.tmp` / `.swp`.
   - Verify symlinks (e.g. `readlink -f $(command -v grok)`) and open file descriptors before deleting binaries or logs.

   > [!IMPORTANT]
   > **Do not delete (intentional / active):** `pve2` `/var/lib/vz/dump/vzdump-lxc-*.tar.zst` (DR backups from `lxc-emergency-backup.sh`), `pve1` `/mnt/newdrive/template/iso/` (boot/utility ISOs), `reverse-proxy` `/mnt/logs` & `k8s` `/mnt/caddy-logs` (live Caddy log store), `vpns` `/etc/resolv.pre-tailscale-backup.conf` (Tailscale-managed), Pulse's live `nodes.enc.backup*` / `api_tokens.json.backup`, and OS/package-managed files (`/etc/pve/authkey.pub.old`, `*.dpkg-old`, `/etc/lvm/lvm.conf.bak`).

2. **Cap `systemd-journald` & clean APT caches (all hosts)**

   Ensure `/etc/systemd/journald.conf.d/99-homelab-size.conf` is in place on every node, then vacuum and clear APT caches:

   ```ini
   [Journal]
   SystemMaxUse=200M
   MaxRetentionSec=1month
   ```

   ```bash
   sudo systemctl restart systemd-journald
   sudo journalctl --vacuum-size=150M
   sudo apt-get clean
   ```

3. **Verify & run VS Code Server prune**

   Confirm `/etc/cron.d/prune-vscode-server` (or root crontab on `lab-vm`/`scratch-pc`) is present on all nodes except `nas`, and optionally trigger an immediate run (see [VS Code Server Prune](./vscode-server-prune.md)).

4. **Run `fstrim` & compare disk usage**

   Run `fstrim -av` on bare-metal hosts and VMs (`pve1`, `pve2`, `docker-services`, `nas`, `lab-vm`, `scratch-pc`), run `pct fstrim` on `pve1` for all running LXCs (see §3.1), and compare before/after `df -h` across the fleet.

## 🔐 4. Configs and secrets

Live secrets and host-only configs - run the on-demand scraper after unlocking God Mode SSH:

```bash
ai-key-unlock
# ensure agent is loaded in this shell
source ~/.ssh/ai-key-agent.sh

/opt/dev/homelab_repo/nodes/ai-tools/services/configs-and-secrets-backup/scrape-configs-and-secrets.sh
```

- **Output:** `/opt/dev/secrets_vault/configs_and_secrets/` (layout mirrors remote paths).
- **Not for cron** — run when needed, then move/copy the vault offline.

## 🌐 5. Router settings

### Automated export (preferred)

Cron on **ops** (CT 112) runs `capture-mikrotik-config.sh` every 3 hours:

- Uses `svc_backup` (or configured SSH user) against the router.
- Commits and pushes changes directly to private Gitea repository (`kp/mikrotik-config`).
- Human-readable RouterOS script; tracked with full Git version control and history.

### Manual binary backup (full state)

Includes secrets; not human-readable:

```bash
/system backup save name=mybackup password=[SECRET]
```

### Manual text export

```bash
/export file=fullconfig
```

Download from **Files** in Winbox/WebFig and store offline.

## 🐳 6. Docker host — Kopia (archived / inactive)

Previously ran on **docker-services**. Retired scripts and docs are archived under `archive/scripts/kopia/`. If revived, initialise fresh host credentials under `/opt/scripts/Backups/Kopia/config/` rather than reusing legacy config.

| Path | Role |
| :--- | :--- |
| `/opt/scripts/Backups/Kopia/homelab-backup-kopia.sh` | Backup runner (symlink) |
| `/opt/scripts/Backups/Kopia/config/main-repo.config` | Client config (secret) |
| `/opt/scripts/Backups/Kopia/config/main-repo.config.kopia-password` | Repo password (secret) |
| `/opt/scripts/Backups/Kopia/global.kopiaignore` | Exclusion list |
| `/mnt/nas/Apps/Kopia/homelab-backup` | Repository data |

### Snapshot sets

| Command | Root | Purpose |
| :--- | :--- | :--- |
| `sudo kopia-backup data` | `/data` | Host data tree |
| `sudo kopia-backup srv` | `/srv` | Service configs and app state under `/srv` |
| `sudo kopia-backup docker` | `/var/lib/docker/volumes` | Named Docker volumes |
| `sudo kopia-backup maintenance` | — | Kopia maintenance |

### Typical backup window

Stop Docker only if you need consistent volume snapshots for write-heavy stacks (recommended for a full `docker` pass):

```bash
sudo /opt/homelab-repo/nodes/docker-services/scripts/docker-ctl.sh stop

sudo kopia-backup data
sudo kopia-backup srv
sudo kopia-backup docker
sudo kopia-backup maintenance

sudo /opt/homelab-repo/nodes/docker-services/scripts/docker-ctl.sh start
```

If scripts are installed as documented:

```bash
sudo docker-ctl.sh stop    # if that name is on PATH
sudo kopia-backup srv
# …
sudo docker-ctl.sh start
```

Then copy or sync the **repository** on the NAS to offline/offsite media and spot-check in Kopia UI or CLI.

### Verify

```bash
CFG=/opt/scripts/Backups/Kopia/config/main-repo.config

sudo kopia --config-file "$CFG" repository status
sudo kopia --config-file "$CFG" snapshot list
sudo kopia --config-file "$CFG" content stats
```

Policy for a path (example):

```bash
sudo kopia --config-file "$CFG" policy get /srv
```

### Restore (outline)

1. Ensure client config + password are present under `/opt/scripts/Backups/Kopia/config/`.
2. Confirm repository path is reachable (`/mnt/nas/Apps/Kopia/homelab-backup`).
3. List snapshots, pick an ID, restore into a **staging** path first when possible:

```bash
CFG=/opt/scripts/Backups/Kopia/config/main-repo.config
sudo kopia --config-file "$CFG" snapshot list
sudo kopia --config-file "$CFG" snapshot restore [SNAPSHOT-ID] /tmp/restore-staging/
```

4. Move data into the live path (e.g. a Docker volume) only after checking ownership and service stop/start.

> [!WARNING]
> Restoring directly over a live volume with the stack running can corrupt databases. Stop the stack (or the single service) first.

Exclusions and rationale: [Appendix A](#appendix-a-kopia-exclusions).

## 🛡️ 7. Proxmox Backup Server

Primary guest protection is **PBS** datastore **`pbs-linux`** (path on PBS host: `/mnt/datastore/pbs`). Schedule and retention are configured on PBS; see [Proxmox Backup Server](../00_Infrastructure/proxmox/proxmox-backup-server.md).

> [!NOTE]
> Older workflow used `vzdump` files under host dump paths. Prefer PBS.

### What a guest backup includes

- **Root filesystem** of each scheduled VM/CT.
- **Additional disks / mount points** only when **Backup** is enabled for that disk in the guest hardware config (Proxmox UI tick box).
- Point-in-time as of the job (e.g. daily ~04:00 snapshot mode) — not continuous replication.

### Offline / secondary copy of the datastore

When taking an offline copy of verified PBS data:

1. Confirm PBS verify jobs and schedules look healthy.
2. From a backup PC, sync the datastore (e.g. WinSCP/FreeFileSync/rsync) from the PBS host path for **`pbs-linux`** to local offline storage.
3. Prefer **mirror** with deletion on the destination.
4. Optionally count files/dirs before and after sync (PBS trees are large because of `.chunks`).

> [!WARNING]
> **SMR External HDDs & Why Naive `tar -czf` Fails**
> 
> - **Let SMR drives settle**: Consumer SMR HDDs slow down sharply once their write cache fills (~20–30 GB). If a file-by-file sync stalls, pause it and leave the drive powered on and idle for **20–30 minutes** so its firmware can flush the cache before resuming or unmounting.
> - **Why the previous `tar -czf` fallback failed in practice (~3.8 MB/s)**:
>   - Plain `tar` walks PBS's `65,536` `.chunks` subdirectories (`0000`–`ffff`) in hash order at queue depth 1, which makes the source 5400 RPM HDD seek-bound (~3.8 MB/s despite ~80 MB/s sequential read capability).
>   - Adding `gzip` (`-z`) wastes CPU for virtually zero space savings because PBS chunks are already Zstd-compressed and AES-256-GCM encrypted.
> - **Improved sequential archive workaround (inode-sorted, uncompressed `.tar`)**: Sorting files by inode reduces random seeks on the source HDD, while omitting `gzip` removes unnecessary CPU overhead and still produces a single sequential write stream for an SMR destination (run in Git Bash / WSL / Linux — avoid PowerShell `>`; expect a ~15–30s pause at startup while `find`/`sort` builds the list):
>   
>   ```bash
>   ssh root@[PBS-IP] "cd /mnt/datastore/pbs && (find . -mindepth 1 -xdev -type d -printf '%P\0'; find . -mindepth 1 -xdev ! -type d -printf '%i\t%P\0' | sort -zn | cut -zf2-) | tar --no-recursion --null -T - -cf -" > "/path/to/external-drive/pbs-linux.tar"
>   ```
> - **Preferred long-term alternatives to SMR HDDs**: Streaming a full ~200 GB archive is only a workaround rather than a true incremental workflow. Better options:
  1. **Offline / offsite copy (preferred):** Keep using **WinSCP Synchronize**, but target an **external SSD** (or CMR HDD) instead of the SMR HDD. Removing the SMR write-cache cliff lets WinSCP's incremental chunk sync finish in seconds–minutes while keeping the copy air-gapped.
  2. **On-site secondary copy (`pve2` spare SATA SSD):** Prefer a **second PBS instance on `pve2` running a scheduled PBS Pull Sync Job** over a raw file-copy script or a second PVE backup job. Pull Sync transfers only new deduplicated chunks, avoids inconsistent mid-GC copies, avoids doubling PVE guest backup I/O, and keeps `pve2`'s copy isolated from `pve1` compromises. *(Note: `pve2`'s spare 256 GB SATA SSD is tight relative to the ~199 GB `pbs-linux` datastore, so pair it with tighter retention or a larger SSD; it complements rather than replaces an offline/offsite copy.)*

### Proxmox host settings (no third-party backup scripts)

Do not use third-party Proxmox host-backup repositories or blind `/etc` / `pmxcfs` tarball restores, even when rebuilding the same machine. Restoring an old `/etc` archive over a fresh Proxmox install risks stale disk UUIDs and mismatched point-release configs. Instead, Proxmox host recovery relies on:

1. A clean Proxmox VE USB install ([Proxmox Installation](../00_Infrastructure/proxmox/installation.md)).
2. Git-tracked host scripts ([Proxmox Host Bootstrap](../../nodes/pve1/deployment.md)).
3. The `pve1` section of `scrape-configs-and-secrets.sh` (PBS keys/tokens, `storage.cfg`, `jobs.cfg`, `firewall/*.fw`, guest `.conf` files, `.link` rules, `fstab`, `interfaces`, `hd-idle`, `smartd.conf`, and root crontab), paired with an offline copy of the PBS encryption key.

## 📜 8. Logs (optional)

- Sync or backup logs over **SMB** to offsite storage.

## 🗄️ 9. NAS and bulk media (optional)

Large media libraries from the NAS VM are **not** synced.

- Sync or backup NAS shares over **SMB** to offsite storage.


---

## 📎 Appendix A: Kopia exclusions

Archived ignore file: `archive/scripts/kopia/global.kopiaignore` (previously symlinked into the runtime dir). Keep this appendix and any future ignore list in sync if Kopia is revived.

### Example ignore patterns

```cfg
# Data exclusions
scripts/Downloads/Old/yt-dlp/logs

# SRV exclusions
pinchflat/config/
adguard/work/data/querylog.json.*
pihole/etc-pihole/pihole-FTL.db
jellyfin/config/data/metadata
loki/data/chunks/fake
filebrowser-quantum/tmp
qbittorrentvpn/supervisord.log.*

# Docker volume exclusions
influxdb_influxdb-data/_data/engine/
nextcloud_nextcloud_data/_data/data/appdata_oc4oguxacss8/preview
nextcloud_nextcloud_data/_data/data/nextcloud.log.*
open-webui_openwebui_data/_data/uploads

# Common
**/cache/**
**/preview/**
**/*.tmp
**/*.temp
**/*.swp
**/*.log.*
```

### Rationale

| Service            | Target Path / File                      | Rationale                                                                         |
| :----------------- | :-------------------------------------- | :-------------------------------------------------------------------------------- |
| **Pinchflat**      | `pinchflat/config/db/pinchflat.db`      | ⚠️ Large database; contains settings but grows significantly.                     |
| **AdGuard**        | `querylog.json.*`                       | ✅ Rotated logs; safe to exclude.                                                  |
| **Pi-hole**        | `pihole-FTL.db`                         | ✅ Query history; non-essential for restoration.                                   |
| **Jellyfin**       | `.../data/metadata`                     | ℹ️ Posters and NFOs; excluding forces a full library rescan.                      |
| **InfluxDB**       | `.../_data/engine/`                     | ✅ Historical logs; safe if `.bolt` and `.sqlite` are kept.                        |
| **Loki**           | `.../chunks/fake`                       | ✅ Historical logs; dashboard history will be lost.                                |
| **File Browser**   | `.../tmp`                               | ✅ Temporary staging area; 100% safe to exclude.                                   |
| **qBittorrentVPN** | `.../supervisord.log.*`                 | ✅ Rotated logs; safe to exclude.                                                  |
| **Uptime Kuma**    | `.../ib_logfile0`<br>`.../ibdata1`      | 🛑 **Critical**: Mutually dependent. Exclude both or neither to avoid corruption. |
| **Open WebUI**     | `.../_data/uploads`                     | ℹ️ AI analysis uploads; only exclude if originals exist elsewhere.                |
| **Nextcloud**      | `.../mariadb/ib_logfile0`               | 🛑 **Critical**: Redo Log; required for database integrity.                       |
| **Nextcloud**      | `.../preview/`<br>`.../nextcloud.log.*` | ✅ Thumbnails and rotated logs; safe to exclude.                                   |
