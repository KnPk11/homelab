# ops: Master Bootstrap Guide

> **Hostname:** `ops` | **IP:** `192.168.50.112` | **Proxmox:** CT 112 | **Type:** Proxmox LXC (Operations Plane)

This node (`ops`, `192.168.50.112`, Proxmox CT 112) is the dedicated **unattended operations and background automation plane**. It isolates periodic network monitoring, alerting dispatchers, and router backup captures from interactive development workstations.

This node operates on a strict **Infrastructure as Intent** methodology. Do not edit tracked config directly on the server. Instead, push updates to Git, synchronise the node from `ai-tools` (`sync-nodes <node>`), and re-run service deployment steps.

**Secrets are decrypted into `/srv/<service>/` (`0600`).** Git tracks SOPS-encrypted `nodes/ops/services/homelab-watch/telegram.env` and `nodes/ops/services/namecheap-ddns/ddns.env` (encrypted with the Master Admin `age` key). After a nuke-and-pave, unlock Master SOPS on `ai-tools` (`sops-key-unlock`) and deploy `/srv/namecheap-ddns/ddns.env` and `/srv/homelab-watch/telegram.env` before services run.

---

## 1. System Bootstrap & Scripts

* Follow the **[Universal Node Bootstrap Guide](../../docs/00_Infrastructure/universal-node-bootstrap.md)** to install prerequisites and link this node to GitOps.
* **LXC spec:** [Ops Proxmox LXC](../../docs/00_Infrastructure/proxmox/guests/ops.md) — VMID, disk, IP, firewall groups.
* **Universal VS Code Workspace:**
  To support the standard multi-folder [`home.code-workspace`](../../shared/vscode/home.code-workspace) with clean Git scanning:
  ```bash
  mkdir -p /opt/dev /data /srv /mnt
  ln -sfn /opt/dev/homelab_repo /opt/dev/homelab_repo
  ln -sfn /opt/dev/homelab_repo/shared/vscode/home.code-workspace /root/home.code-workspace
  git config --global --add safe.directory /opt/dev/homelab_repo
  git config --global --add safe.directory /opt/dev/homelab_repo
  ```
  When connecting via VS Code Remote-SSH to `ops`, open `/root/home.code-workspace`.

---

## 2. Services on this node

| Service | Schedule | Description |
| :--- | :--- | :--- |
| [Namecheap Dynamic DNS](services/namecheap-ddns/deployment.md) | Every 5 mins (cron) | Synchronises residential WAN IPv4 with `ip.[DOMAIN]` |
| [Homelab Watch](services/homelab-watch/deployment.md) | On-demand / timers | Alert dispatch gateway to Telegram (`telegram.env`) |
| [Monthly Audit Reminder](services/monthly-audit-reminder/deployment.md) | First Sunday of each month 09:00 (timer) | Scheduled notification to trigger audit runs |
| [WAN Saturation](services/wan-saturation/deployment.md) | Every minute (timer) | Monitors `pppoe-out1` saturation via router telemetry |
| [MikroTik Config Capture](services/mikrotik-config/deployment.md) | Every 3 hours (cron) | Pushes RouterOS exports to private Gitea via `svc_backup` |
| [Disk & Log Hygiene](scripts/deploy-hygiene.sh) | Every 3 days (`cron.d`) + `logrotate` | Prunes stale VS Code Server builds (`--keep-extra 0`) and rotates `ops` cron logs |
