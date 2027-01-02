# pve2: Master Bootstrap Guide

> **Hostname:** `pve2` | **IP:** `192.168.50.110` | **Proxmox:** Host (Hypervisor, Standalone / Unclustered) | **Type:** Bare-Metal (Lenovo ThinkCentre M70q Gen 2)

This node is the **secondary standalone Proxmox VE hypervisor**. Shared hypervisor scripts live under [`shared/proxmox/`](../../shared/proxmox/) and are synced to `/opt/dev/homelab_repo` via GitOps.

This node operates on a strict **Infrastructure as Intent** methodology. Do not treat one-off shell edits on the host as source of truth — update the repo, push to `main`, and sync via `sync-nodes.sh pve2`.

**Secrets are not in Git.** Host-local credentials (`/etc/pve/priv/storage/pbs-*.{enc,pw}` and `/srv/homelab-watch/telegram.env`, `0600`) stay off the repo clone and are backed up off-repo by `scrape-configs-and-secrets.sh`.

## 1. Hardware Specifications

| Spec | Value |
| :--- | :--- |
| **Chassis / Model** | Lenovo ThinkCentre M70q Gen 2 (`11MY002XUK`) |
| **BIOS** | `M3JKT47A` (2026-07-16) |
| **CPU** | Intel Core i5-11400T (6 cores / 12 threads) |
| **RAM** | 32 GB DDR4 (2× 16 GB @ 3200 MT/s) |
| **Primary Drive** | 1 TB NVMe SSD (`PNY CS3030`) — Proxmox OS & `local-lvm` |
| **Secondary Drive** | None (empty 2.5" SATA bay) |
| **NIC** | Intel `I219-V (14) [8086:15fa]` (`e1000e` on `nic0` / `vmbr0`; stock defaults under observation) |

## 2. System Bootstrap & Base Configuration

*   Follow the **[Proxmox Installation Guide](../../docs/00_Infrastructure/proxmox/installation.md)** and **[Universal Node Bootstrap Guide](../../docs/00_Infrastructure/universal-node-bootstrap.md)** to install Proxmox VE, configure no-subscription repos, and clone `/opt/dev/homelab_repo`.
*   **Headless GRUB & NVMe Stability (`/etc/default/grub`):**
    *   `GRUB_TIMEOUT=0`, `GRUB_RECORDFAIL_TIMEOUT=0`, `GRUB_TERMINAL=console` (unattended headless boots).
    *   `GRUB_CMDLINE_LINUX_DEFAULT="quiet nvme_core.default_ps_max_latency_us=0 reboot=efi"` (disables NVMe APST deep sleep to prevent controller drops, and uses UEFI reset to avoid ThinkCentre M70q Gen 2 ACPI warm-reboot hangs).
*   **NIC Observation Note:**
    *   `tso`, `gso`, `gro`, and `EEE` are intentionally left at **stock kernel defaults** (`on` / `enabled - inactive`) to observe whether `I219-V (14)` on kernel `7.0.x` is free of the `e1000e` hang seen on `pve1`. If a hang ever occurs, apply the `ethtool` `post-up` rules from [hardware.md](../../docs/00_Infrastructure/proxmox/hardware.md#proxmox-nic-hang-intel-i219-v--realtek).

## 3. Services & Host Scripts

| Component | Type | Schedule / Trigger | Runbook / Config |
| :--- | :--- | :--- | :--- |
| **NIC Hang Recovery** | Script | Every 5m (`cron`) | [`shared/proxmox/fix-network.sh`](../../shared/proxmox/fix-network.sh) (`/usr/local/bin/fix-network.sh` symlink; [hardware.md](../../docs/00_Infrastructure/proxmox/hardware.md#proxmox-nic-hang-intel-i219-v--realtek)) |
| **Thermal Safety Watchdog** | Service / Timer | Every 30s (`systemd`) | [`shared/proxmox/thermal-watchdog/deployment.md`](../../shared/proxmox/thermal-watchdog/deployment.md) (`Warn: 80°C`, `Crit: 90°C`) |
| **CPU Power Profile** | Script (`CLI`) | On-demand / optional boot persist | [`shared/proxmox/pve-cpu-mode.sh`](../../shared/proxmox/pve-cpu-mode.sh) (`/usr/local/sbin/pve-cpu-mode`; [hardware.md](../../docs/00_Infrastructure/proxmox/hardware.md#cpu-frequency--power-throttling-runtime--travel-mode)) |
| **Guest Snapshots** | Script | Daily at 02:00 (`cron`) | `0 2 * * * /usr/local/bin/proxmox-snapshot.sh` (symlink to `shared/proxmox/proxmox-snapshot.sh`) |
| **PBS Backups** | Proxmox Job | Daily at 04:20 (`vzdump`) | `pbs-linux` (`backup-pve2-pbs-linux`); `pbs-windows` also configured in `/etc/pve/storage.cfg` |
| **Cluster Firewall** | Script | On boot / network change | [`shared/proxmox/firewall.sh`](../../shared/proxmox/firewall.sh) (`pve-firewall` enabled/running; auto-detects `pve2`) |
| **Pulse Host Agent** | Service (`systemd`) | Continuous | `pulse-agent.service` ([setup.md](../../docs/02_Services/pulse/setup.md)) |
| **SSH Doorbell** | Observability | PAM `sshd` login | [deployment.md](../../shared/observability/ssh-doorbell/deployment.md) |
| **Auth Log Shipping** | Service / Timer | Continuous + 5m heartbeat | `rsyslog` + `auth-ship-heartbeat.timer` → `syslog` ([rollout.sh](../../shared/observability/auth-ship/rollout.sh)) |
| **Weekly Sweep** | Service / Timer | Weekly (`systemd`) | `weekly-sweep.timer` (`--checks reboot`, [rollout.sh](../../shared/observability/weekly-sweep/rollout.sh)) |
| **Intel TCO Watchdog** | Hardware | *Disabled (deferred)* | [intel-hardware-watchdog.md](../../docs/00_Infrastructure/proxmox/intel-hardware-watchdog.md) |

> [!NOTE]
> **Host Settings Backup**
>
> Do not use third-party Proxmox `/etc` backup scripts. Host-local configs and PBS keys (`/etc/pve/priv/storage/`, `storage.cfg`, `jobs.cfg`, `firewall/*.fw`, guest `.conf` files, `50-pmx-nic*.link`, `fstab`, `interfaces`, `smartd.conf`, and root crontab) are backed up on-demand by [`scrape-configs-and-secrets.sh`](../ai-tools/services/configs-and-secrets-backup/scrape-configs-and-secrets.sh).

### Guest startup order

Proxmox starts `nas` (101, order 1), waits 30 seconds, then starts `docker-services` (100, order 2) followed by `docker-critical` (113, order 3) and `docker-data` (114, order 4). The sequence controls VM starts only. It does not check application readiness.

VM 113 uses DHCP with a MikroTik reservation for `192.168.50.83` on MAC `BC:24:11:66:01:E2`. Update the reservation if the NIC changes. After rebuilding the guest, confirm its identity and restore automatic startup on `pve2`.

```bash
qm config 113 | grep -Fx 'name: docker-critical' && qm set 113 --onboot 1 --startup order=3
qm config 113 --current | grep -E '^(onboot|startup):'
```

## 4. Disaster Recovery Standby (`pve1` Failover)

Because `pve1` hosts `pbs` (and the physical 320 GB SATA HDD) plus core infrastructure LXCs (`104`, `106`, `108`, `112`), `pve2` keeps a lightweight offline failover kit:

- [Media workbench CT 116](../media-workbench/deployment.md) uses the [host GPU collector](services/media-gpu/deployment.md) and is included in the Linux PBS job.
- **Parked `CT 905` (`ai-tools-dr`, `192.168.50.115/24`, `onboot: 0`, stopped):** Offline clone of `CT 105 (ai-tools)` with a unique VMID/IP/MAC, `ai-tools-dr` permitted in `[group ssh-adm]`, `proxmox-snapshot.sh` configured to skip `stopped` + `onboot: 0` containers, and Pulse alerts disabled via `"pve2:pve2:905": {"disabled": true}` in `/etc/pulse/alerts.json`. Do **not** start `CT 905` while `CT 105` is running on `pve1` (shared Telegram bot token).
- **Pre-travel LXC dumps (`/var/lib/vz/dump/`):** Compressed `vzdump` `.tar.zst` archives of `pve1`'s other LXCs (`104`, `106`–`112`) for immediate `pct restore <id> /var/lib/vz/dump/vzdump-lxc-<id>-*.tar.zst --storage local-lvm` if `pve1` fails while away.
- **Manual refresh from `ai-tools` (after `ai-key-unlock`):**
  ```bash
  # Refresh LXC dumps (104, 106–112) and prune previous copies
  /opt/dev/homelab_repo/shared/proxmox/lxc-emergency-backup.sh

  # Also refresh parked CT 905 (ai-tools-dr)
  /opt/dev/homelab_repo/shared/proxmox/lxc-emergency-backup.sh --refresh-905
  ```

## 5. Shared Firewall & Script Deployment

The [shared firewall script](../../shared/proxmox/firewall.sh) generates `/etc/pve/firewall/113.fw` from its inline VM 113 rules. For live policy changes, arrange a timed rollback to the previous state. Run `pve-firewall compile` and confirm fresh SSH connections from both `ai-tools` and `vpns` before cancelling rollback.

Allow DHCP, trusted SSH and ping, the Anytype group, TCP 9103 from the reverse proxy only and TCP 9001 from VM 100 only. Drop other unsolicited inbound traffic. Both Anytype forwards target VM 113. Use the host CPU model for MongoDB and check AVX support before moving this guest.

`firewall.sh`, `fix-network.sh`, and `proxmox-snapshot.sh` are shared across `pve1` and `pve2` without duplication:

```bash
# Apply host & guest firewall rules (auto-detects hostname pve2)
sudo /opt/dev/homelab_repo/shared/proxmox/firewall.sh

# Ensure symlinks for cron & CLI scripts
ln -sfn /opt/dev/homelab_repo/shared/proxmox/proxmox-snapshot.sh /usr/local/bin/proxmox-snapshot.sh
ln -sfn /opt/dev/homelab_repo/shared/proxmox/fix-network.sh /usr/local/bin/fix-network.sh
ln -sfn /opt/dev/homelab_repo/shared/proxmox/pve-cpu-mode.sh /usr/local/sbin/pve-cpu-mode
```
