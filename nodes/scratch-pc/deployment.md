# scratch-pc: Master Bootstrap Guide

> **Hostname:** `scratch-pc` | **IP:** `192.168.50.85` | **Proxmox:** N/A (Bare-Metal) | **Type:** Bare-Metal Compact Workstation

This node is a **bare-metal disposable dev workstation** (`scratch-pc`, `192.168.50.85`) dedicated to local web app prototyping, automated tests, and hosting self-contained services.

This node follows **Infrastructure as Intent**: prefer tracked scripts and documentation in Git; keep local disposable testbeds reproducible.

---

## 1. Node Specifications

| Item | Specification |
| :--- | :--- |
| **Hostname** | `scratch-pc` (`192.168.50.85`) |
| **Type** | Bare-metal single-board / compact workstation |
| **CPU / Arch** | x86_64 |
| **RAM** | ~1.88 GiB usable physical memory |
| **Storage** | 28.9 GiB eMMC flash (`/dev/mmcblk1`) |
| **Operating System** | Debian 13 (Trixie), systemd 257 |
| **Primary User** | `k` (service user), `root` (administration) |

---

## 2. System Bootstrap & GitOps

* Follow the **[Universal Node Bootstrap Guide](../../docs/00_Infrastructure/universal-node-bootstrap.md)** to install base prerequisites and link this node to GitOps.

---

## 3. Memory & Tiered Swap Architecture (`zram` + `/swapfile`)

`scratch-pc` is constrained by ~1.88 GiB of physical RAM and relatively slow eMMC flash storage. Under memory-heavy multi-agent workloads (such as Paperclip running its web server, embedded PostgreSQL, and spawning multiple OpenCode agent processes), memory pressure historically caused severe eMMC swap thrashing, 100% I/O wait, and complete host lockouts.

To permanently resolve this and ensure full responsiveness, the host implements a **tiered compressed RAM and fallback swap architecture**:

```text
Filename        Type        Size (KiB)    Priority    Role
/dev/zram0      partition   ~962,556      100         Ultra-fast compressed in-memory swap (Primary)
/swapfile       file        2,097,148     -2          Fallback on-disk swap (Secondary safety net)
```

### Key Benefits
* **Greatly Resurrects Heavy Services**: Heavy services such as **Paperclip** and **OpenCode** run stably without stuttering or crashing the host. Dynamic allocations and memory spikes are absorbed immediately by compressed RAM at memory bus speeds (nanosecond latency).
* **Zero eMMC Storage Thrashing**: Active working pages are held in fast `zram`, completely avoiding slow eMMC flash read/write stalls.
* **Eliminates Flash Wear**: The on-disk `/swapfile` acts strictly as an overflow safety net and remains at 0% utilisation during typical operation.

### Implementation Details

1. **Compressed In-Memory Swap (`zram`)**:
   Managed via `systemd-zram-generator` in `/etc/systemd/zram-generator.conf`:
   ```ini
   [zram0]
   zram-size = min(ram / 2, 1024)
   compression-algorithm = zstd
   swap-priority = 100
   ```
   Provides ~940 MiB of compressed RAM with `zstd`/`lz4` compression, delivering an effective ~2.5 GiB of headroom at RAM speeds.

2. **2 GiB On-Disk Fallback Swap (`/swapfile`)**:
   The legacy swap partition (`/dev/mmcblk1p3`) has been deactivated in favour of a standard 2 GiB file:
   ```bash
   fallocate -l 2G /swapfile
   chmod 600 /swapfile
   mkswap /swapfile
   swapon /swapfile
   ```
   Persisted in `/etc/fstab`:
   ```text
   /swapfile    none    swap    sw    0    0
   ```

3. **Kernel Swappiness Optimisation**:
   Configured in `/etc/sysctl.d/99-swappiness.conf`:
   ```ini
   vm.swappiness = 10
   ```
   Instructs the Linux virtual memory manager to prioritise physical memory page retention and avoid premature swapping.

---

## 4. Example Services Hosted on this Node

* **Pulse Agent**: Homelab metrics and telemetry reporting agent.
* **System Usage Stats (`sys-stats`)**: Port `10482`, systemd service `ocstats.service`. Real-time telemetry dashboard for `scratch-pc` reverse-proxied via `https://sys-stats.example.com`.
* **StoryCards (`storycards`)**: Port `33363`, systemd services `storycards.service`, `storycards-worker.service`, `storycards-fetcher.service`. Reverse-proxied via `https://storycards.example.com`. SQLite database snapshots and configuration backed up automatically to OpenMediaVault.
* **Homelab Command Centre (`homelab-dashboard`)**: Port `8088`, systemd service `homelab-dashboard.service`.
* **NVIDIA Model Benchmark (`nvidia-model-bench`)**: Port `8585`, systemd service `nvidia-model-bench.service`.
* **Night-Time Ambient Web App (`night-time`)**: Port `10750`, systemd unit `night-time.service`. Reverse-proxied via `https://sleep.example.com`.
* **Eurostar Price Tracker (`eurostar-tracker`)**: Port `5000`, systemd unit `eurostar-tracker.service`.
* **Markpress Preview Server (`markpress`)**: Port `8010`, systemd unit `markpress.service` (located in `/opt/dev/web-apps-private/markpress`).

### 4.1 Host Observability & Security Daemons

Shared fleet daemons deployed on `scratch-pc` via central rollout scripts. Because they inherit credentials directly from `/etc/ssh/telegram.env` and utilise generic fallback profiles, they do not require local sub-service stub directories in Git:

| Service | Type | Scope on `scratch-pc` | Runbook |
| :--- | :--- | :--- | :--- |
| **SSH Doorbell** | Observability | PAM `sshd` login alerts to Homelab Watch | [deployment.md](../../shared/observability/ssh-doorbell/deployment.md) |
| **Web-Compromise Watch** | Security | Process scan for reverse shells (`nc`, `socat`) on any UID | [deployment.md](../../shared/observability/web-compromise-watch/deployment.md) |

---

## 5. Firewall & Network

* Managed via [`scripts/ufw.sh`](scripts/ufw.sh).
* Reverse proxy routes through LAN Caddy (`reverse-proxy`, `192.168.50.101`).

### Dormant K3s worker

`scratch-pc` keeps its K3s agent disabled until worker capacity is needed. The [cluster runbook](../k8s/deployment.md#2-cluster-topology--compute-workers) covers joining the node. Outbound TCP `6443` to the control plane is covered by the default outbound policy.

The firewall script permits Flannel VXLAN (`8472/udp`) and kubelet metrics (`10250/tcp`) from the configured cluster peers (`k8s` and `lab-vm`). It blocks other sources before the broad LAN allows and blocks inbound access to the Kubernetes API port on this worker.

The script preserves the existing routed allowance between addresses in the K3s pod CIDR (`10.42.0.0/16`). The former StoryCards NodePort `30363` has been retired. StoryCards runs directly on this host behind Caddy.

Run `sudo ./scripts/ufw.sh` from the node directory to reset and rebuild the firewall declaratively (matching the `docker-services` pattern). It sets deny defaults for incoming and routed traffic, restricts web backend ports to Caddy and K3s ports to cluster peers ahead of the broad trusted LAN, VPN, and Tailscale rules, and allows routed traffic within the K3s pod CIDR (`10.42.0.0/16`).

---

## 6. Storage & Automated Backups to OpenMediaVault (PBS Protected)

Because `scratch-pc` is physical hardware not directly snapshotted by Proxmox Backup Server (PBS), stateful app data is automatically backed up to OpenMediaVault (`192.168.50.90` / VM 101):
* **NFS Automount**: `192.168.50.90:/webapp_backups` mounted at `/mnt/nas` via systemd automount in `/etc/fstab` (backing `/mnt/nas/Apps/webapp_backups/` on OMV).
* **Backup Destination**: `/mnt/nas/` (`Apps/webapp_backups/` on OMV).
* **Backup Script**: `/usr/local/bin/homelab-scratch-backup.sh`.
  - Performs a clean non-blocking SQLite hot backup (`.backup`) of `storycards` (`stories.db`).
  - Checks app state and runtime configuration from both web app trees, Copyparty and Soundboard in a local ZIP. The runner uses `age` with the Master Admin public recipient and verifies the encrypted copy before publishing `webapp_backup_<TIMESTAMP>.zip.age` (`0600`).
  - Decrypt on a trusted recovery machine with `age -d -i keys.txt -o apps.zip webapp_backup_YYYYMMDD_HHMMSS.zip.age`. Restore configuration from `config/` using the original paths, ownership and permissions.
  - Keeps the seven newest successful backups.
* **Systemd Timer**: `scratch-apps-backup.timer` triggers `scratch-apps-backup.service` daily at midnight local time with up to five minutes of jitter (`Persistent=true`).

---

## 7. Kernel & Headless Boot (`/etc/default/grub` & USB Quirk)

On bare-metal `CherryTrail` hardware, `/etc/default/grub` keeps `intel_idle.max_cstate=1` for stability, keeps `usbcore.autosuspend=-1`, and disables GRUB's graphical menu wait for headless reboots:

```ini
GRUB_TIMEOUT=0
GRUB_RECORDFAIL_TIMEOUT=0
GRUB_TERMINAL=console
GRUB_CMDLINE_LINUX_DEFAULT="intel_idle.max_cstate=1 quiet usbcore.autosuspend=-1"
```

Apply changes with `update-grub`.

> [!IMPORTANT]
> **CherryTrail Hardware Quirks (`YT8.2x64.001` BIOS / `8086:22b5` xHCI):**
> - **USB 3.0 Port Enumeration:** The built-in `Realtek RTL8152` NIC (`usb 1-3`) and internal 4-port hub (`usb 1-4`) fail to enumerate (`can't set config #2, error -110` / `unable to enumerate USB device`) at boot unless an active USB **data** device (e.g. a wireless mouse nano-dongle or USB flash drive; a 5V-only USB device is not sufficient) is plugged into the **USB 3.0 port (`1-2`)**. Once booted and Ethernet is up, the dongle can be unplugged — since AC power-loss auto-boot does not work anyway (see below), it is only needed temporarily during initial boot (unless you want unattended OS reboots to recover without re-inserting one).
> - **AC Power-Loss Recovery:** In BIOS (`Advanced` → `Chipset Configuration` → `Miscellaneous` → `State After G3`), `S0` (Power On) is already set, but auto power-on after AC power loss does not function reliably on this hardware. Expect manual power-on after mains outages.


## Repository layout

Use real directories under `/opt/dev` for `homelab_repo`, `web-apps`, `web-apps-private` and `scratch-apps-backup`. The backup timer runs the installed script in `/usr/local/bin`. Check paths before reinstalling external scripts or units. Older upstream copies still refer to the former application directories. Recreate Python environments at their new paths on a fresh installation.
