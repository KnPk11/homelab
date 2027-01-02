# scratch-pc: Master Bootstrap Guide

> **Hostname:** `scratch-pc` | **IP:** `192.168.50.85` | **Proxmox:** N/A (Bare-Metal) | **Type:** Bare-Metal Compact Workstation

This node is a **bare-metal disposable dev workstation** (`scratch-pc`, `192.168.50.85`) repurposed as a LAN streaming client. Moonlight is installed under `/opt/moonlight` alongside a minimal LXQt + Openbox + LightDM desktop and PipeWire audio; host pairing remains pending.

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
* [Media workbench](../media-workbench/deployment.md) now serves Copyparty and sys-stats. [Lab VM](../lab-vm/services/web-apps/deployment.md) hosts Command Centre and its local apps. The legacy app units, Copyparty timers, helper scripts, and `/opt/dev` application checkouts have been removed from this host.

### 4.1 Host Observability & Security Daemons

Shared fleet daemons deployed on `scratch-pc` via central rollout scripts. Because they inherit credentials directly from `/etc/ssh/telegram.env` and utilise generic fallback profiles, they do not require local sub-service stub directories in Git:

| Service | Type | Scope on `scratch-pc` | Runbook |
| :--- | :--- | :--- | :--- |
| **SSH Doorbell** | Observability | PAM `sshd` login alerts to Homelab Watch | [deployment.md](../../shared/observability/ssh-doorbell/deployment.md) |
| **Web-Compromise Watch** | Security | Process scan for reverse shells (`nc`, `socat`) on any UID | [deployment.md](../../shared/observability/web-compromise-watch/deployment.md) |

### 4.2 Minimal Desktop & Moonlight Streaming Client

* **Graphical stack**: Minimal Xorg (`xserver-xorg-core`, `xserver-xorg-input-libinput`), `lxqt-core`, `lxqt-config`, `openbox`, `qterminal`, `lightdm` + `lightdm-gtk-greeter`, `qt6-qpa-plugins`, `qt6-svg-plugins`, and `pipewire` / `pipewire-pulse` / `pipewire-alsa` / `wireplumber` / `pavucontrol-qt` (installed with `--no-install-recommends`, `graphical.target` enabled, login prompt required).
* **Moonlight**: Extracted AppImage under `/opt/moonlight/squashfs-root` (world-readable/executable so `k` can launch `/usr/local/bin/moonlight`), with desktop entry at `/usr/local/share/applications/moonlight.desktop`. The bundled AppImage uses the Qt `xcb` (X11) plugin.
* **CherryTrail VA-API decode**: User `k` belongs to `video`, `render`, and `audio`. `/etc/environment.d/50-cherrytrail-vaapi.conf` and the Moonlight launcher set `LIBVA_DRIVER_NAME=i965` (Intel CherryView supports hardware H.264 decode via `i965`, not HEVC). Select **H.264** in Moonlight settings.

---

## 5. Firewall & Network

* Managed via [`scripts/ufw.sh`](scripts/ufw.sh).
* Reverse proxy routes through LAN Caddy (`reverse-proxy`, `192.168.50.101`).

### Dormant K3s worker

`scratch-pc` keeps its K3s agent disabled until worker capacity is needed. The [cluster runbook](../k8s/deployment.md#2-cluster-topology--compute-workers) covers joining the node. Outbound TCP `6443` to the control plane is covered by the default outbound policy.

The firewall script permits Flannel VXLAN (`8472/udp`) and kubelet metrics (`10250/tcp`) from the configured cluster peers (`k8s` and `lab-vm`). It blocks other sources before the broad LAN allows and blocks inbound access to the Kubernetes API port on this worker.

The script preserves the existing routed allowance between addresses in the K3s pod CIDR (`10.42.0.0/16`). The former StoryCards NodePort `30363` has been retired, and StoryCards now runs on `lab-vm` behind Caddy.

Run `sudo ./scripts/ufw.sh` from the node directory to reset and rebuild the firewall declaratively (matching the `docker-services` pattern). It sets deny defaults for incoming and routed traffic, restricts web backend ports to Caddy and K3s ports to cluster peers ahead of the broad trusted LAN, VPN, and Tailscale rules, and allows routed traffic within the K3s pod CIDR (`10.42.0.0/16`).

---

## 6. Retired web application backups

The `scratch-apps-backup` timer, service, `/usr/local/bin/homelab-scratch-backup.sh` helper, and `/opt/dev/scratch-apps-backup` checkout have been removed. PBS now covers VM 103 and CT 116. Preserve the historical encrypted archives on OMV. The former Copyparty NFS export and `nfs-server` service have been removed and disabled; the scanner uses a read-only SFTP connection to CT 116.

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

Only `/opt/dev/homelab_repo` remains under `/opt/dev` for on-demand GitOps (`sync-nodes`) and fleet observability rollouts. The `web-apps` and `web-apps-private` checkouts now live on `lab-vm` and `media-workbench`.
