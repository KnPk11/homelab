# OliveTin Deployment Notes

Lightweight bare-metal web console on **`reverse-proxy`** (`127.0.0.1:1337`, proxied by Caddy at `https://olivetin.<domain>` behind `access_policy_lan`) for quickly viewing banned IPs, unbanning them across CrowdSec and Fail2Ban, and scrubbing them from the public `banned.<domain>` widget.

### Layout

| Path | Role |
| :--- | :--- |
| `.../olivetin/config.yaml` | Tracked OliveTin config (binds `127.0.0.1:1337`, `exec:` + `regex:` IP validation) |
| `.../olivetin/unban-ip.sh` | Unbans IP from CrowdSec (decisions + alerts), Fail2Ban, and scrubs `fail2ban-monitor` |
| `.../olivetin/list-banned.sh` | Displays current 24h widget IPs, CrowdSec decisions, and Fail2Ban active bans |
| `.../olivetin/sudoers-olivetin` | Narrow `NOPASSWD` sudoers rule for `/usr/local/bin/unban-ip.sh` and `list-banned.sh` |
| `.../olivetin/deploy-olivetin.sh` | Installs `.deb` if absent, creates `olivetin` user, deploys scripts/config/drop-in, restarts service |

### Security Model

* **Network isolation:** OliveTin binds strictly to `127.0.0.1:1337` and is only reachable via Caddy's `access_policy_lan` (LAN, WireGuard, and Tailscale).
* **Least privilege:** A systemd drop-in (`/etc/systemd/system/OliveTin.service.d/override.conf`) runs `OliveTin.service` as the unprivileged `olivetin` system user.
* **Command safety:** Both actions use OliveTin's `exec:` array (never `shell:`), strict regex validation for the IP argument, and root-owned scripts under `/usr/local/bin/` with a narrow `/etc/sudoers.d/olivetin-unban` rule.

### Deployment Strategy

> **Prerequisite:** Node must be bootstrapped via the [reverse-proxy Master Guide](../../deployment.md) so `/opt/homelab-repo` is present and syncing.

1. **Run the deploy script**:
   ```bash
   sudo /opt/homelab-repo/nodes/reverse-proxy/services/olivetin/deploy-olivetin.sh
   ```
2. **Verify service status**:
   ```bash
   systemctl status OliveTin.service
   ```
