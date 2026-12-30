# pve1: Master Bootstrap Guide

> **Hostname:** `pve1` | **IP:** `192.168.50.100` | **Proxmox:** Host (Hypervisor, Standalone / Unclustered) | **Type:** Bare-Metal (Lenovo ThinkCentre M70q)

This node is the **primary standalone Proxmox VE hypervisor** (host for core infrastructure LXCs and PBS storage). Tracked scripts live in Git; host-local secrets (e.g. firewall env) stay off the disposable clone.

This node operates on a strict **Infrastructure as Intent** methodology. Do not treat one-off shell edits on the host as source of truth — update the repo, pull (or copy) scripts, then re-run them.

**Secrets are not in Git.** Prefer host-local files next to runtime (e.g. `firewall.env` beside the firewall script on the host, or under a dedicated path). After a nuke-and-pave, restore those from the secrets vault before re-applying firewall rules.

If this machine ever suffers a catastrophic failure, follow the guides below in order.

## 1. Hardware Specifications

| Spec | Value |
| :--- | :--- |
| **Chassis / Model** | Lenovo ThinkCentre M70q (`11DUS49T00`) |
| **BIOS** | `M2WKT65A` (2026-05-28) |
| **CPU** | Intel Core i5-10400T (6 cores / 12 threads) |
| **RAM** | 32 GB DDR4 (2× 16 GB @ 3200 MT/s) |
| **Primary Drive** | 1 TB NVMe SSD (`GIGABYTE GP-GSM2NE3100TNTD`) — Proxmox OS & `local-lvm` |
| **Secondary Drive** | 320 GB 2.5" SATA HDD (`WDC WD3200BEVT-08A23T1`) — PBS datastores (`hd-idle` 20m) |
| **NIC** | Intel `I219-V (11) [8086:0d4d]` (`e1000e` on `nic0` / `vmbr0`; `tso`/`gso`/`gro`/`eee` off) |

## 2. System Bootstrap & Scripts

*   Follow the **[Universal Node Bootstrap Guide](../../docs/00_Infrastructure/universal-node-bootstrap.md)** to install prerequisites and link this node to GitOps where appropriate.

## 3. Services & Host Scripts

| Component | Type | Schedule / Trigger | Runbook |
| :--- | :--- | :--- | :--- |
| **Thermal Safety Watchdog** | Service / Timer | Every 30s (`systemd`) | [`shared/proxmox/thermal-watchdog/deployment.md`](../../shared/proxmox/thermal-watchdog/deployment.md) |
| **CPU Power Profile** | Script (`CLI`) | On-demand / optional boot persist | [`shared/proxmox/pve-cpu-mode.sh`](../../shared/proxmox/pve-cpu-mode.sh) (`/usr/local/sbin/pve-cpu-mode`; [hardware.md](../../docs/00_Infrastructure/proxmox/hardware.md#cpu-frequency--power-throttling-runtime--travel-mode)) |
| **NIC Hang Recovery** | Script | Every 1m (`cron`) | [`shared/proxmox/fix-network.sh`](../../shared/proxmox/fix-network.sh) ([hardware.md](../../docs/00_Infrastructure/proxmox/hardware.md#proxmox-nic-hang-intel-i219-v--realtek)) |
| **Guest Snapshots** | Script | Daily at 02:00 (`cron`) | `0 2 * * * /usr/local/bin/proxmox-snapshot.sh` |
| **Cluster Firewall** | Script | On boot / network change | [`shared/proxmox/firewall.sh`](../../shared/proxmox/firewall.sh) *(see below)* |
| **HDD Spindown (`hd-idle`)** | Service (`systemd`) | 20 min idle (`sda` PBS HDD) | `/etc/default/hd-idle` (`-i 1200 -c ata`) |
| **SSH Doorbell** | Observability | PAM `sshd` login | [deployment.md](../../shared/observability/ssh-doorbell/deployment.md) |
| **Intel TCO Hardware Watchdog** | Hardware | Autonomous PCH reset | [intel-hardware-watchdog.md](../../docs/00_Infrastructure/proxmox/intel-hardware-watchdog.md) |

> [!NOTE]
> **Host Settings Backup**
>
> Do not use third-party Proxmox `/etc` backup scripts. Host-local configs and PBS keys (`/etc/pve/priv/storage/`, `storage.cfg`, `jobs.cfg`, `firewall/*.fw`, guest `.conf` files, `50-pmx-nic*.link`, `fstab`, `interfaces`, `hd-idle`, `smartd.conf`, and root crontab) are backed up on-demand by [`scrape-configs-and-secrets.sh`](../ai-tools/services/configs-and-secrets-backup/scrape-configs-and-secrets.sh).

### Firewall secrets (host-local)

```bash
# On pve1, next to the script (or after symlink layout you prefer):
sudo cp /opt/dev/homelab_repo/shared/proxmox/firewall.env.example \
  /opt/dev/homelab_repo/shared/proxmox/firewall.env
sudo chmod 600 /opt/dev/homelab_repo/shared/proxmox/firewall.env
# edit firewall.env — then:
sudo /opt/dev/homelab_repo/shared/proxmox/firewall.sh
```

> Prefer moving `firewall.env` out of the clone later (same pattern as UFW on `.95`) if you want the GitOps tree fully free of host secrets.
