# Proxmox Hardware Management & Troubleshooting

> [!NOTE]
> #Proxmox #Infrastructure #Hardware #Storage #Networking

## Debian VM swap policy

Use **ZRAM as the only swap device by default** on Debian VMs, including Cloud-Init clones. Keep the system disk free of swap partitions and swap files so the root filesystem can grow into adjacent space. Proxmox hosts and LXCs have separate memory policies.

### Default configuration

Use Debian’s `zram-tools` with the following settings in `/etc/default/zramswap`. Enable `zramswap.service` at boot.

| Setting | Value |
| --- | --- |
| `ALGO` | `lz4` |
| `PERCENT` | `50` |
| `PRIORITY` | `100` |

The 50% limit sets the logical size of the compressed swap device. ZRAM consumes RAM as pages are stored, and the memory saved depends on how well those pages compress. Review workload limits and RAM allocation if pressure persists.

### When to add disk swap

Consider disk-backed swap if representative workloads still cause short bursts of memory pressure or out-of-memory kills after checking guest and container limits. Attach a **dedicated virtual disk** so its capacity can change independently of the system disk. Record the reason and size in the guest runbook.

Register the swap disk by UUID in `/etc/fstab` with a lower priority than ZRAM, for example `sw,pri=10,nofail`. Verify both priorities with `swapon --show` after reboot. If the disk is excluded from backups, document how to recreate it after a restore.

### Verification

Run these checks after provisioning and after reboot. Expect an active `/dev/zram0` at priority 100 and only documented additional swap devices.

```bash
systemctl is-enabled zramswap
systemctl is-active zramswap
sudo zramctl
sudo swapon --show
```

## Drive Management

### Thin Provisioning Strategy

When using thin-provisioned storage pools (LVM-Thin or ZFS), you can safely over-allocate VM disk space. Proxmox only consumes physical space as data is actually written.

#### Maintaining Efficiency (Reclaiming Space)

To ensure deleted files inside a VM actually free up space on the Proxmox host:

1.  **Discard Flag**: Ensure the **Discard** checkbox is enabled in the VM's **Hardware** → **Hard Disk** settings in Proxmox.
2.  **fstrim**: Enable the periodic TRIM service inside the VM to notify Proxmox of deleted blocks.
    - **Applicability**: Only applicable to **VMs**.
    - **LXCs**: Not needed; the Proxmox host manages the filesystem for LXCs and handles TRIM globally.

**Enable on Linux VMs:**

```bash
sudo systemctl enable --now fstrim.timer
```

### Enlarging a VM Drive

#### Step 1: Expand Disk in Proxmox

1. Log into the **Proxmox Web Interface**.
2. Navigate to your **VM** → **Hardware** tab.
3. Select the target **Hard Disk** and choose **Resize** from **Disk Action**.
4. Specify the **Size Increment**.

#### Step 2: Check the partition layout and grow the root partition

Use this procedure for a plain ext4 root partition with adjacent free space or a single trailing swap partition. Inspect `lsblk -f` and `findmnt /` first. Take a Proxmox snapshot before editing the partition table.

If an old swap partition blocks growth, verify [ZRAM](#debian-vm-swap-policy) and sufficient available RAM first. Disable only the identified disk swap device with `swapoff`. Remove its entry from `/etc/fstab`. For guests without hibernation, set `RESUME=none` in `/etc/initramfs-tools/conf.d/resume`, clear any obsolete kernel resume argument and rebuild all boot images with `sudo update-initramfs -u -k all`.

Remove the identified inactive swap partition if present. Extend the root partition into the available space, preserving its start sector and boot flags.

#### Step 3: Refresh Partition Table

```bash
sudo partprobe /dev/[DEVICE]
```

Confirm the kernel sees the new partition size with `lsblk`. If the old size persists, reboot and check again before continuing.

#### Step 4: Expand Filesystem

Grow the filesystem to fill the new partition space:

```bash
# For EXT4 (Debian default)
sudo resize2fs /dev/[PARTITION]
```

#### Step 5: Verify

Check the expanded filesystem with `df -h /`. After reboot, verify the root mount, [swap configuration](#verification) and guest services.

### NVMe Controller Hangs & APST (`nvme_core.default_ps_max_latency_us=0`)

Consumer NVMe drives (notably Phison E12 models such as the `PNY CS3030`) can suffer controller timeouts or PCIe lockups under Autonomous Power State Transitions (APST) or live extended self-tests (`nvme-reset-wq` stuck in `D`-state, `/sys/class/nvme/nvme0/state` reporting `dead`). Some controllers also resume an incomplete `smartctl -t long` across power resets, which can trigger GRUB `failure reading sector` errors on reboot until the self-test finishes.

1. **Disable NVMe APST deep power states** in `/etc/default/grub`:
   ```ini
   GRUB_CMDLINE_LINUX_DEFAULT="quiet nvme_core.default_ps_max_latency_us=0"
   ```
   Apply and verify:
   ```bash
   update-grub
   ```
2. **Avoid live extended self-tests on root NVMe:** Run `smartctl -t long` offline (for instance, in a USB-NVMe enclosure) rather than against an actively mounted Proxmox root NVMe.
3. **If a drive hangs mid-test and fails to boot:** Let the firmware self-test finish in an external enclosure (`smartctl -d sntrealtek -a /dev/sdX`), clear any EFI dirty bit (`fsck.vfat -a`) and replay/check the root journal (`e2fsck -p -f` via loop device without activating a colliding `pve` VG), then reinstall into the host.

## Proxmox NIC Hang (Intel i219-V / Realtek)

Common on Lenovo Tiny units and other mini-PCs. The network link drops under heavy load, showing `Detected Hardware Unit Hang` in `dmesg`.

### Symptoms

The classic "NIC hang" manifests as:

- `dmesg` shows: `e1000e: Detected Hardware Unit Hang`
- Network link drops under heavy load
- Requires physical cable reset to recover

> [!NOTE]
> **Root Cause**: In 90% of Intel e1000e hang cases on Proxmox/Mini-PCs, the issue is the card overwhelming the buffer. Throttling the interrupt rate usually stops the hanging without sacrificing much performance.

### Immediate Fix

Disable problematic offload features:

```bash
ethtool -K [NIC] tso off gso off
```

### Permanent Fix

Add the following `post-up` commands to your `/etc/network/interfaces` file:

```cfg
auto vmbr0
iface vmbr0 inet static
        address [IP]/24
        gateway [GATEWAY]
        bridge-ports [NIC]
        bridge-stp off
        bridge-fd 0
        # Fixes software offloading hangs
        post-up /usr/sbin/ethtool -K [NIC] tso off gso off gro off
        # Fixes hardware "sleep" hangs
        post-up /usr/sbin/ethtool --set-eee [NIC] eee off
```

### Auto-Heal Script

The auto-heal script is tracked in Git under [`shared/proxmox/fix-network.sh`](../../../shared/proxmox/fix-network.sh) and symlinked on the Proxmox host. It uses **active multi-target probing** (never passive ARP cache checks, which false-trigger once idle entries expire after `gc_stale_time`), verifies physical link carrier (`carrier=1`), requires two consecutive failed rounds across off-host physical peers (`192.168.50.1` + peer Proxmox host), and enforces a 10-minute cooldown with 30-minute circuit-breaker backoff.

1. **Deploy Symlink & Permissions**:
   ```bash
   chmod +x /opt/dev/homelab_repo/shared/proxmox/fix-network.sh
   ln -sfn /opt/dev/homelab_repo/shared/proxmox/fix-network.sh /usr/local/bin/fix-network.sh
   ```

2. **Schedule via Crontab**:
   ```text
   * * * * * /usr/local/bin/fix-network.sh
   ```

### Verification & Testing

> [!IMPORTANT]
> Always verify the script's logic with `--dry-run` before scheduling it to avoid accidental network lockouts.

#### 1. Dry-Run Against Live Targets

Ensure the script confirms reachability without touching the NIC:

```bash
/opt/dev/homelab_repo/shared/proxmox/fix-network.sh --dry-run --verbose
```

- **Success**: Exits `0` after confirming active ICMP or `REACHABLE` L2 ARP on at least one off-host peer.

#### 2. Dry-Run Simulated Failure (Two-Strike Verification)

Verify that an unreachable target triggers the two-strike confirmation and logs the planned bounce without actually dropping the link:

```bash
/opt/dev/homelab_repo/shared/proxmox/fix-network.sh --dry-run --verbose --targets "192.168.50.253"
```

- **Success**: Runs two rounds 10 seconds apart and prints `[DRY-RUN] ... Would run: ip link set nic0 down && sleep 3 && ip link set nic0 up`.

#### 3. Test the Link Bounce Action (Real Test)

Verify that Proxmox can successfully toggle the interface and recover. Your SSH session will freeze for 3–6 seconds. **Do not close the window.**

```bash
ip link set [NIC] down && sleep 3 && ip link set [NIC] up
```

- **Success**: Terminal hangs briefly, then reconnects.
- **Failure**: Connection does not return; physical cable reset required.

Logs are written to `/var/log/network-repair.log` and `journalctl -t fix-network` only when a carrier drop or recovery bounce occurs.

## Late Shutdown Hang / Slow Power-Off (ThinkCentre Tiny)

On Lenovo ThinkCentre Tiny hosts (`pve1` and `pve2`), `systemctl poweroff` can stall or stay powered on (~13W draw) **after** networking, Proxmox guests, LVM monitoring (`lvm2-monitor` / `dm-event`), and filesystems have already stopped cleanly.

- **Observed behaviour in `journalctl -b -1`:** Logs stop cleanly at `systemd-shutdown[1]: Syncing filesystems and block devices.` → `systemd-journald: Journal stopped`, meaning the delay occurs afterwards inside late `systemd-shutdown` teardown or kernel ACPI S5 power-off (no further disk logs are written past that point).
- **Data safety:** Once `Journal stopped` has been reached (or after explicitly stopping guests with `qm shutdown` + `sync`), root filesystems have already been synced and remounted read-only — cutting AC power after waiting a couple of minutes has booted cleanly without journal orphan errors.
- **To diagnose live (if ever needed):** Attach a monitor during `systemctl poweroff` and temporarily remove `quiet` from `GRUB_CMDLINE_LINUX_DEFAULT` to see the exact kernel/teardown line where it pauses.

## CPU Frequency & Power Throttling (Runtime / Travel Mode)

When Intel Turbo Boost is enabled in BIOS, Proxmox hosts using the `intel_pstate` driver (`active` mode) can still be throttled or put into a quieter, cooler operational profile at runtime from Linux — with no BIOS changes or reboots required.

### Quick Helper Script (`pve-cpu-mode`)

Tracked at [`shared/proxmox/pve-cpu-mode.sh`](../../../shared/proxmox/pve-cpu-mode.sh) and symlinked to `/usr/local/sbin/pve-cpu-mode` on each Proxmox host (also runnable directly from `ai-tools` after `ai-key-unlock` to control both `pve1` and `pve2` at once):

```bash
pve-cpu-mode                        # show live profile, clocks, governor/EPP, temp & watts
pve-cpu-mode sample 60              # 60s RAPL watts/Wh, clocks, CPU%, intr/s & temps (parallel across pve1 & pve2)
pve-cpu-mode sample 300 -i 10 -q    # 5-min quiet sample (summary only)
pve-cpu-mode balanced               # Turbo ON, powersave + balance_performance
pve-cpu-mode quiet                  # Turbo ON, 75% max_perf_pct + balance_power
pve-cpu-mode travel --persist       # Turbo OFF (base clock cap), persists across reboots
pve-cpu-mode performance            # restore stock Proxmox performance (& clear persistence)
```

### 1. Inspect Current State (Manual `sysfs`)

```bash
cat /sys/devices/system/cpu/intel_pstate/no_turbo
cat /sys/devices/system/cpu/intel_pstate/max_perf_pct
cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor
cat /sys/devices/system/cpu/cpu0/cpufreq/energy_performance_preference
cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_max_freq
```

### 2. Softer Operational Profiles (Immediate, Reverted on Reboot)

- **Percentage Turbo cap (keeps moderate boost, trims peak heat/fan noise):**
  ```bash
  echo 75 | sudo tee /sys/devices/system/cpu/intel_pstate/max_perf_pct
  ```
- **Disable Turbo Boost in Linux (pins ceiling to base clock — e.g. 2.0 GHz / 1.3 GHz):**
  ```bash
  echo 1 | sudo tee /sys/devices/system/cpu/intel_pstate/no_turbo
  # Restore later:
  echo 0 | sudo tee /sys/devices/system/cpu/intel_pstate/no_turbo
  ```
- **Switch to `powersave` governor with balanced EPP (drops idle/light clocks cleanly):**
  ```bash
  for cpu in /sys/devices/system/cpu/cpu*/cpufreq; do
    echo powersave | sudo tee "$cpu/scaling_governor" >/dev/null
    echo balance_power | sudo tee "$cpu/energy_performance_preference" >/dev/null
  done
  ```
  *(Available governors: `performance`, `powersave`. Available EPP values: `default`, `performance`, `balance_performance`, `balance_power`, `power`.)*
- **Explicit MHz ceiling per thread (value in kHz, e.g. `2800000` for 2.8 GHz):**
  ```bash
  for f in /sys/devices/system/cpu/cpu*/cpufreq/scaling_max_freq; do
    echo 2800000 | sudo tee "$f" >/dev/null
  done
  ```

### 3. Making a Travel/Quiet Profile Persistent Across Reboots (Optional)

Use `/etc/tmpfiles.d/cpu-power.conf` so `systemd-tmpfiles` reapplies the cap automatically at boot (delete the file and reboot, or echo defaults back, to revert):

```ini
# /etc/tmpfiles.d/cpu-power.conf
w /sys/devices/system/cpu/intel_pstate/max_perf_pct - - - - 75
# Or disable Turbo Boost completely without changing BIOS:
# w /sys/devices/system/cpu/intel_pstate/no_turbo - - - - 1
```

Apply immediately without rebooting:

```bash
sudo systemd-tmpfiles --prefix=/sys/devices/system/cpu --create
```
