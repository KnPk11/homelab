# Homelab Cleanup & Disk Hygiene Playbook

> [!NOTE]
> #Maintenance #Cleanup #Disk #Proxmox #Docker #VSCode

## 📖 1. Description

Operator playbook for keeping homelab hosts, VMs, and LXCs lean. Run on demand after upgrade rounds, when disk usage creeps up, or ahead of a major backup window (see [Backup Playbook](./backup-playbook.md) and [Security Audit Playbook](./security-audit-playbook.md)).

## 🧹 2. Fleet Maintenance Cleanup Procedure (On-Demand)

Repeatable workflow executed from `ai-tools` across all nodes in `inventory.yml`. Always unlock God Mode SSH (`ai-key-unlock && source ~/.ssh/ai-key-agent.sh`) and present a **read-only audit report first** before deleting ad-hoc files.

1. **Audit & remove leftover upgrade backups and temp files**

   Scan `/root`, `/home`, `/tmp`, `/var/tmp`, `/srv`, `/opt`, `/etc` for stale `.bak*`, `.pre-*`, `.sql`, `.tar*`, `.tgz`, `.zip`, `.tmp`, `.swp`, and upgrade backup directories.

   - **Known recurring spots:**
     - `pulse`: `/opt/pulse/config-backups/pulse.backup.*` and `/etc/pulse.backup.*` (upgrade copies containing large `metrics.db` files).
     - `reverse-proxy`: `/srv/caddy/backups/` (old Caddy binaries and `Caddyfile.bak*`).
     - `docker-services`: `/srv/*/pre-upgrade*.sql`, `/srv/backups/`, stale `*.bak*`, and Nextcloud `updater-*` directories.
     - `lab-vm` & `scratch-pc`: `/root/*.tar.gz`, stale app logs, old `openclaw.json.bak*`, `copyparty.conf.bak*`, and `story-cards/backups/`.
     - `ai-tools`: inactive older versions under `~/.antigravity-hub-server/bin/` (verify the running version via `ps` first) and stray `/root/.bash_history-*.tmp` / `.swp`.
   - **Pre-delete checks:** Verify symlinks (e.g. `readlink -f $(command -v grok)`) and open file descriptors before deleting binaries or logs.

   > [!IMPORTANT]
   > **Do not delete (intentional / active):** `pve2` `/var/lib/vz/dump/vzdump-lxc-*.tar.zst` (DR backups from `lxc-emergency-backup.sh`), `pve1` `/mnt/newdrive/template/iso/` (boot/utility ISOs), `reverse-proxy` `/mnt/logs` & `k8s` `/mnt/caddy-logs` (live Caddy log store), `vpns` `/etc/resolv.pre-tailscale-backup.conf` (Tailscale-managed), Pulse's live `nodes.enc.backup*` / `api_tokens.json.backup`, and OS/package-managed files (`/etc/pve/authkey.pub.old`, `*.dpkg-old`, `/etc/lvm/lvm.conf.bak`).

2. **Cap `systemd-journald` & clean APT caches (all hosts)**

   Ensure `/etc/systemd/journald.conf.d/99-homelab-size.conf` is deployed on every node (see §4.5), then vacuum journals and clear APT package caches:

   ```bash
   sudo systemctl restart systemd-journald
   sudo journalctl --vacuum-size=150M
   sudo apt-get clean
   ```

3. **Verify & run VS Code Server prune**

   Confirm `/etc/cron.d/prune-vscode-server` (or root crontab on `lab-vm`/`scratch-pc`) is present on all nodes except `nas`, and optionally trigger an immediate run (see [VS Code Server Prune](./vscode-server-prune.md)).

4. **Run `fstrim` & compare disk usage**

   Run `fstrim -av` on bare-metal hosts and VMs (`pve1`, `pve2`, `docker-services`, `nas`, `lab-vm`, `scratch-pc`), run `pct fstrim` on `pve1` for all running LXCs (see §4.1), and compare before/after `df -h` across the fleet.

## 🔄 3. Pre-Upgrade Snapshots & Avoiding Guest Clutter

Prefer a **Proxmox VM/LXC snapshot** (briefly stopping the service/DB or using maintenance mode / quiescing) over ad-hoc tarballs, `.bak` copies, or SQL dumps inside the guest — it covers ~95% of upgrade rollbacks without littering the guest filesystem.

- **Exceptions (~5%):** Take an in-guest logical DB dump only for major DB engine upgrades or risky schema migrations, and delete it once verified.
- **Automated pruning:** `shared/proxmox/proxmox-snapshot.sh` runs daily (`02:00`) on Proxmox hosts and automatically prunes any snapshot older than 14 days (prefix with `keep-` to pin one).
- **Not a backup:** Snapshots replace ad-hoc pre-upgrade guest dumps, not scheduled off-host PBS backups.

### Detached Proxmox disks

Check unused disks against guest configuration, snapshot references, verified backups and the rollback plan. Report the volume ID and allocated space before proposing removal.

- From 14 January 2027, check VM 100 on `pve2` for the former 100 GiB application disk `local-lvm:vm-100-disk-1`. Confirm the guest still uses only its 64 GiB system disk, the old volume is detached and all snapshot references have expired. Verify a recent single-disk PBS backup and service health. Identify the disk by volume ID because the unused slot can change. Preserve existing snapshots and obtain deletion approval during cleanup.

## ⚙️ 4. Scheduled & Component Hygiene

### 4.1 Thin-disk TRIM (`fstrim` & `pct fstrim`)

**Check timer status** (run on Proxmox hosts and each VM):

```bash
systemctl is-enabled fstrim.timer
systemctl status fstrim.timer --no-pager
systemctl list-timers fstrim.timer --no-pager
```

**Enable if missing** (VMs / bare-metal hosts only):

```bash
sudo systemctl enable --now fstrim.timer
```

**Run on demand** (safe; can take a while on large disks):

```bash
sudo fstrim -av

# On Proxmox hosts: also trim running LXCs so thin LVM reclaims freed blocks
for ct in $(pct list | awk 'NR>1 && $2=="running" {print $1}'); do pct fstrim "$ct"; done
```

### 4.2 VS Code remote sessions

Automated via `shared/scripts/prune-vscode-server.sh` every 3 days at `03:00` across all homelab nodes except `nas` (OMV), keeping active + newest + 1 extra build (`--keep-extra 0` on `ops`). See [VS Code Server Prune](./vscode-server-prune.md) for deployment, cron setup, and manual dry-run/apply commands.

### 4.3 Docker clean-up (`docker-services`)

**Automated weekly prune:**

A systemd timer (`docker-prune.timer`, weekly on Sunday at `03:30` ahead of the `04:20` PBS window) runs `nodes/docker-services/scripts/docker-prune.sh` to reclaim unused images and build cache older than 7 days (`until=168h`), followed by `fstrim` on `/`:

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

- **Images** — automated weekly (`until=168h`). Dormant stacks with locally built images (e.g. Airflow) will need a local rebuild (`docker build`) if pruned while stopped.
- **Volumes** — **never** bulk-prune blindly; only remove named volumes you are sure are disposable, even if Portainer shows them as inactive because a stack is offline.
- **Test DBs** — drop large throwaway PostgreSQL (or similar) volumes manually when finished.

### 4.4 Nextcloud `occ` janitor (optional)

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

### 4.5 Systemd journal size cap

The [Docker VM journal policy](../../nodes/docker-services/deployment.md#system-journal) sets 500M each for persistent and runtime storage, with one month of retention. The standard 200M example for smaller nodes uses `/etc/systemd/journald.conf.d/99-homelab-size.conf`:

```ini
[Journal]
SystemMaxUse=200M
MaxRetentionSec=1month
```
