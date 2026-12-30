# Debian VM Provisioning Guide

> [!NOTE]
> #Proxmox #Infrastructure #Provisioning #Debian #Linux #VM

This guide provides a standard blueprint for creating a Debian-based virtual machine on Proxmox.

## Phase 1: Obtain the Installation Media

1. **Download Debian**: Fetch the **Netinst ISO** from the [official Debian website](https://www.debian.org/download).
2. **Upload to Proxmox**:
    - Select your **local** storage in the Proxmox sidebar.
    - Select **ISO Images** → **Upload**.
    - Select your Debian ISO and complete the upload.

## Phase 2: Create the VM (Recommended Settings)

Click **Create VM** and follow these tab-specific recommendations:

### 1. General
- **Name**: Give it a descriptive name (e.g., `debian-server`).
- **VM ID**: Leave as default unless managing a specific ID range.

### 2. OS
- **ISO image**: Select the Debian ISO uploaded in Phase 1.
- **Guest OS**: Type: `Linux`, Version: `6.x - 2.6 Kernel`.

### 3. System
- **SCSI Controller**: `VirtIO SCSI single`.
- **Qemu Agent**: **Check this box**. (Required for Proxmox to see IP addresses and handle clean shutdowns).

### 4. Disks
- **Storage**: `local-lvm` (or your preferred thin pool).
- **Disk Size**: 32GB is a good standard.
- **SSD Emulation**: **Check this box** (Optimises for flash storage).
- **Discard**: **Check this box** (Crucial for reclaiming space).

### 5. CPU
- **Cores**: 2 (Adjust based on workload).
- **Type**: `host` (Provides best performance by passing through host CPU features).

### 6. Memory
- **Memory (MiB)**: 2048 (2GB) is plenty for a headless server.
- **Ballooning Device**: Keep checked.

### 7. Network
- **Bridge**: `vmbr0`.
- **Model**: `VirtIO (paravirtualized)`.

## Phase 3: Install Debian

Launch the **Console** and select **Graphical Install**.

1. **Language & Region**: Select your local preferences.
2. **Hostname**: Set a unique hostname (e.g., `homelab-01`).
3. **Users & Passwords**:
    - **Root Password**: Set a strong password.
    - **User Account**: Create a standard user `[USER]` and set a password.
4. **Partitioning**:
    - Select **Guided - use entire disk**.
    - Review the proposed layout before writing it. Keep required boot partitions and allocate the remaining space to root. Use manual partitioning if the guided layout adds swap.
    - **Confirm**: You must select **YES** to write changes to disk.
5. **Software Selection**:
    - **Uncheck**: `Debian desktop environment` and `GNOME`.
    - **Check**: `SSH server` and `Standard system utilities`.
6. **GRUB**: Install the GRUB boot loader to your primary drive (`/dev/sda`).

## Phase 4: Post-Install Configuration

For both manual installs and Cloud-Init clones, install `zram-tools` and apply the [Debian VM swap policy](../hardware.md#debian-vm-swap-policy). Verify ZRAM after the first reboot.

### 1. Install QEMU Guest Agent
Log in as root or use `su -` and run:

```bash
apt update
apt install qemu-guest-agent -y
systemctl start qemu-guest-agent
systemctl enable qemu-guest-agent
```

### 2. Network Wait Override (Optional)
If the "Wait for Network" service fails at boot, apply this fix:

```bash
sudo systemctl edit systemd-networkd-wait-online.service
```

Add the following block:
```ini
[Service] 
ExecStart= 
ExecStart=/usr/lib/systemd/systemd-networkd-wait-online --interface=ens18 --timeout=30
```

> [!TIP]
> Use your standard account for SSH and elevate with `sudo` or `su -` as configured.

## Cloud-Init and VS Code on Docker guests

Install [Docker Bench](../../../02_Services/docker-bench/setup.md) under `/opt/dev/docker-bench-security` for deep audits. Check the new guest appears in both Docker audit loops.

### 1. Clone the template

On `pve2`, create a full clone of Debian 13 template 9000. Choose a unique VM ID, hostname and MAC address. Set the disk size, CPU and memory before first boot. Review the inherited SSH public keys for `debian`, which has passwordless sudo. Reserve the guest address in DHCP and check the host fingerprint before adding it to the SSH inventory.

Before deploying applications, reboot the guest and confirm the SSH host fingerprint is stable. Changing Proxmox Cloud-Init settings after first boot can change the instance ID and cause the guest to generate fresh host keys. Compare `qm cloudinit dump <vmid> meta` on the hypervisor with `cloud-init query instance_id` in the guest. If SSH reports a changed key, verify the fingerprint through the Proxmox console before trusting it. Restore the original host identity only to the same guest, never to a clone.

### 2. Configure emergency console access

Set a unique local root password on each clone after first boot. This gives you a way into the guest through the Proxmox console if networking, SSH or firewall rules prevent remote access. Keep the template free of shared passwords.

1. Connect as `debian` with your SSH key and run `sudo passwd root` interactively. Leave the `debian` password locked and use `sudo` for routine administration.
2. Store the password in Vaultwarden under the VM name. For the VM hosting Vaultwarden, also keep a secure offline recovery copy accessible during an outage.
3. Keep the SSH session open. In Proxmox, select the VM, open **Console**, log in as `root` and run `exit` after confirming access.
4. Verify the effective SSH settings with `sudo sshd -T`. Expect `pubkeyauthentication yes`, `passwordauthentication no` and `kbdinteractiveauthentication no`.

### 3. Prepare the shared workspace

After the [universal bootstrap](../../universal-node-bootstrap.md), run these commands as the Remote-SSH user for a trusted, root-owned checkout.

```bash
git config --global --get-all safe.directory | grep -Fxq /opt/dev/homelab_repo ||
    git config --global --add safe.directory /opt/dev/homelab_repo
git -C /opt/dev/homelab_repo rev-parse --short HEAD
```

Open `/opt/dev/homelab_repo/shared/vscode/home.code-workspace` in VS Code. The **Dev Area** folder uses `/opt/dev` regardless of the login name.
