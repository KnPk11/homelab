# ai-tools: Master Bootstrap Guide

> **Hostname:** `ai-tools` | **IP:** `192.168.50.105` | **Proxmox:** CT 105 | **Type:** Proxmox LXC (Management / AI tooling)

This node is the **management / AI tooling** host. It holds the primary working copy of the GitOps repo under `/opt/dev/homelab_repo` (not only `/opt/homelab-repo`), runs central jobs such as secrets scrape and MikroTik config capture, and should stay isolated from general app workloads.

This node follows **Infrastructure as Intent**: prefer tracked scripts and docs in Git; keep real secrets and generated exports out of the remote repository.

**Secrets are not in Git.** Central vault: `/opt/dev/secrets_vault/`. Per-node secrets live on each host under `/srv/…` or `/opt/scripts/…` and are pulled here by `nodes/ai-tools/services/configs-and-secrets-backup/scrape-configs-and-secrets.sh`. After a nuke-and-pave of this host, restore the vault (and any local keys/SSH config) before relying on scrape/cron jobs.

*   **Secrets Vault (`/opt/dev/secrets_vault/`)**:
    *   This directory contains raw runtime secrets (`.env` files, SSH keys, TLS certificates) scraped from nodes.
    *   It is excluded from Git to prevent accidental leaks of production credentials.
    *   *Security Note: Do NOT schedule `scrape-configs-and-secrets.sh` in crontab anymore. Run it purely on-demand so you can immediately move the generated vault offline, minimising the window that secrets sit on this AI host.*

---

If this machine ever suffers a catastrophic failure, follow the guides below in order.

## 1. System Bootstrap

*   Follow the **[Universal Node Bootstrap Guide](../../docs/00_Infrastructure/universal-node-bootstrap.md)** where it applies (this host may already be the Git source of truth rather than a pure pull-only node).
*   **LXC spec:** [AI Tools Proxmox LXC](../../docs/00_Infrastructure/proxmox/guests/ai-tools.md) — VMID, disk, IP, firewall groups.
*   Clone or restore **`/opt/dev/homelab_repo`** (and remotes) as your working tree.
*   **Operations Migration:** Unattended operations (DDNS, WAN saturation, MikroTik backups, and Homelab Watch reminders) run on the dedicated **[ops CT 112](../ops/deployment.md)** LXC.

## 2. Services on this node

*   [Configs & secrets scraper](services/configs-and-secrets-backup/scrape-configs-and-secrets.sh) — on-demand scraper sweeping remote `/srv` secrets into central vault (script header documents vault layout and `PATH_SWEEPS`).
*   [God Mode + Git SSH key TTL unlock](services/ai-ssh-key/deployment.md) — passphrase-unlock `id_ed25519_ai` (lab) and `id_ed25519` (GitHub; formerly `svc_automation`) into ssh-agent with a **2h TTL** auto-unload watchdog.
*   [SOPS + age (Master vs node keys)](services/sops-key/deployment.md) — Master Admin key in RAM on this host; per-node age keys on appliance boxes. Not the same as God Mode SSH.
*   [Monthly Audit](services/monthly-audit/deployment.md) — interactive snapshot audit run by the AI agent on-demand.
*   [Telegram Terminal](services/telegram-terminal/deployment.md) — Headless mobile terminal wrapper for bash and Antigravity (`agy`) agents via Telegram long-polling.
*   [Disk & Log Hygiene](scripts/deploy-hygiene.sh) — schedules `prune-vscode-server.sh` (`--keep-extra 1`), rotates TTL/prune logs (`/etc/logrotate.d/ai-tools-cron`), and caps `systemd-journald` at `200M`.

## 3. Terminal & Agent Workspace Tooling

*   [Herdr AI Multiplexer](../../docs/05_AI_Tools/herdr/setup.md) — Modern AI-native terminal workspace manager: standalone TUI (`/usr/local/bin/herdr`) and **Herdr Core** (`~/.local/bin/hc`, `~/.local/bin/herdr-core`) for remote SSH sessions created by the native Windows app. Coordinates persistent sessions, layout topologies, and multi-agent workflows (`agy`, `codex`, `claude`) with automatic snapshot state recovery (`herdr server stop` / `hc server stop`).
*   [Termux & tmux Terminal Persistence](../../docs/05_AI_Tools/termux/setup.md) — Traditional terminal persistence via `tmux` and mobile Android access via Termux over SSH.
*   [SSH Key Management & Mobile Access](../../docs/00_Infrastructure/ssh-key-management.md) — Centralised SSH key standard, covering host access, God Mode unlock TTLs, and mobile `id_ed25519_termux` key deployment.
*   [Fleet GitOps Synchroniser (`sync-nodes`)](../../shared/scripts/sync-nodes.sh) — On-demand SSH dispatch tool (`/usr/local/bin/sync-nodes`) to immediately check (`-s`) and pull GitOps updates across target homelab nodes without waiting for cron.

## 4. Related shared tooling

*   Homelab node secrets model: [docker-services deployment](../docker-services/deployment.md).
