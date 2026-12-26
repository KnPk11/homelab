# Homelab Backup Playbook

> [!NOTE]
> #Backup #Maintenance #Proxmox #PBS #MikroTik

## 📖 1. Description

Operator playbook for **backing up and restoring** the homelab. For routine disk hygiene, leftover cleanup, and `fstrim` (which can be run ahead of a backup window or on demand), see the [Cleanup Playbook](./cleanup-playbook.md). Archived Kopia notes live in [Legacy Backup Methods](../99_Archive/maintenance/legacy-backup-methods.md#6-kopia-archived-docker-host-backup).

| Layer                 | What                                 | Where it lives                              |
| :-------------------- | :----------------------------------- | :------------------------------------------ |
| **Guests**            | VMs/CTs                              | Proxmox Backup Server & offline storage     |
| **Media (NAS)**       | Large media libraries                | Offline storage via SMB (excluded from PBS) |
| **Logs**              | reverse-proxy `/mnt/logs`            | Offline storage via SMB (excluded from PBS) |
| **Configs & secrets** | Live `/srv` envs, keys, node configs | On-demand scrape into `secrets_vault`       |
| **Router settings**   | MikroTik config                      | Automated export into `secrets_vault`       |
## ✅ 2. Pre-backup checklist

Daily **PBS** of Linux guests plus an offline **mirror of the `pbs-linux` datastore** (WinSCP to a backup storage) already cover most disaster recovery for disks and CT/VM state. Treat extra weekly app exports as optional, occasional backups. Do not triple-copy the same disk content every week in three formats.

| Manual habit                                      | Still needed?                    | Notes                                                                                   |
| :------------------------------------------------ | :------------------------------- | :-------------------------------------------------------------------------------------- |
| PBS datastore → Off-site disk                     | **Yes** (automate if possible)   | Second copy of guest images                                                             |
| **Vaultwarden** / **AnyType** app export          | **Yes, but rare** (e.g. monthly) | Portable re-import; PBS is image restore, not a clean app migrate                       |
| Pull whole `/opt/dev` (repos/notes) from ai-tools | **Usually no for DR**            | Covered if that guest is in PBS; prefer git remotes / Syncthing for a live Windows tree |
| Manual / SMB copy of `/mnt/logs`                  | Since PBS excludes `mp0`         | Enable Backup on the logs disk *or* keep optional SMB/offline sync (see §6)             |
| Quarterly restore drill                           | **Yes**                          | Restore one CT from PBS (or from the offline mirror) and boot it                        |

1. **Cleanup (optional):** Run the [Cleanup Playbook](./cleanup-playbook.md) ahead of a major backup window if disk usage is elevated.
2. **Repository:** Commit and push untracked changes.
3. **App exports** (portable — useful as less frequent backups):
   - **Vaultwarden / Bitwarden:** encrypted JSON export, password-protected.
   - **AnyType:** File → Export Space → Any-Block / Protobuf (enable options you need).

## 🔐 3. Configs and secrets

Live secrets and host-only configs - run the on-demand scraper after unlocking God Mode SSH:

```bash
ai-key-unlock
# ensure agent is loaded in this shell
source ~/.ssh/ai-key-agent.sh

/opt/dev/homelab_repo/nodes/ai-tools/services/configs-and-secrets-backup/scrape-configs-and-secrets.sh
```

- **Output:** `/opt/dev/secrets_vault/configs_and_secrets/` (layout mirrors remote paths).
- **Not for cron** — run when needed, then move/copy the vault offline.

## 🌐 4. Router settings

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

## 🛡️ 5. Proxmox Backup Server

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

## 📜 6. Logs (optional)

- Sync or backup logs over **SMB** to offsite storage.

## 🗄️ 7. NAS and bulk media (optional)

Large media libraries from the NAS VM are **not** synced.

- Sync or backup NAS shares over **SMB** to offsite storage.
