# nas: Master Bootstrap Guide

> **Hostname:** `nas` | **IP:** `192.168.50.90` | **Proxmox:** VM 101 | **Type:** Proxmox VM (OpenMediaVault)

This node (`nas`, `192.168.50.90`, Proxmox VM 101) is the primary **OpenMediaVault storage appliance** hosting ZFS/Btrfs datasets, SMB shares, and NFS mounts.

This node operates on a strict **Infrastructure as Intent** methodology. Do not edit tracked configurations directly on the server. Instead, push updates to Git, synchronise the node from `ai-tools` (`sync-nodes <node>`), and re-run service deployment steps.

**Secrets are not in Git.** Host-local firewall configurations (`firewall.env`) and storage credentials live outside the disposable GitOps clone. After a nuke-and-pave, restore those from the secrets vault before services will work.

---

## 1. System Bootstrap & Scripts

*   Follow the **[Universal Node Bootstrap Guide](../../docs/00_Infrastructure/universal-node-bootstrap.md)** to install prerequisites and link this node to GitOps.

---

## 2. Services & Host Scripts

| Component | Protocol / Port | Role | Runbook |
| :--- | :--- | :--- | :--- |
| **OpenMediaVault** | 80/443 (Web), SMB, NFS | Central network attached storage | [OpenMediaVault Setup](../../docs/00_Infrastructure/openmediavault/setup.md) |
| **Host Firewall** | Security | Ingress/egress rules | [`scripts/firewall.sh`](scripts/firewall.sh) *(see below)* |
| **SSH Doorbell** | PAM `sshd` | Observability Telegram alert | [deployment.md](../../shared/observability/ssh-doorbell/deployment.md) |

### Firewall Deployment

1. On `nas`, decrypt the SOPS-encrypted firewall environment file (or restore from vault):
   ```bash
   sops -d /opt/dev/homelab_repo/nodes/nas/scripts/firewall.env > /opt/dev/homelab_repo/nodes/nas/scripts/firewall.env
   ```

2. Symlink the script to an execution path:
   ```bash
   ln -s /opt/dev/homelab_repo/nodes/nas/scripts/firewall.sh /usr/local/bin/firewall
   chmod +x /opt/dev/homelab_repo/nodes/nas/scripts/firewall.sh
   ```

3. Run the firewall script to apply the rules:
   ```bash
   sudo firewall
   ```

---

## 3. Related Documentation

*   [NAS Proxmox VM Spec & Storage Pass-through](../../docs/00_Infrastructure/proxmox/guests/nas.md)
*   [OpenMediaVault Post-Install Configuration](../../docs/00_Infrastructure/openmediavault/setup.md)

## Source control archives

VM 113 has a read-only NFSv4 root with two writable archive directories. OMV retains the original parent share for VM 100. The [critical backup files](services/critical-backups/) bind existing storage without copying archives. Do not export the parent Apps directory.

1. Stop the client backup mounts between jobs. Install both `srv-archives-*.mount` units in `/etc/systemd/system/` and create `/srv/archives` as root with mode 0755.
2. Run `systemctl daemon-reload` and `systemctl enable --now srv-archives-gitea.mount srv-archives-github.mount`. Verify both bind sources.
3. Replace the former `/etc/exports.d/gitea.exports` with `/etc/exports.d/critical.exports` (0644). Run `systemctl daemon-reload` to refresh NFS dependencies. Run `exportfs -ra`. Check `exportfs -v` and confirm both units appear in `systemctl show nfs-server.service -p Wants -p After`.
4. On VM 113 install both client mount units and matching runners. Verify each directory independently. To revert, stop both client mounts, restore the previous single export, reload exports and restore the matching Gitea unit and runner together.
