# OliveTin Deployment Notes

Lightweight bare-metal web console on **`reverse-proxy`** (`127.0.0.1:1337`, proxied by Caddy at `https://ctrl.<domain>` behind `access_policy_lan`) for quickly viewing banned IPs, unbanning them across CrowdSec and Fail2Ban, and scrubbing them from the public `banned.<domain>` widget.

Secrets (admin username and Argon2id password hash) live outside Git under **`/srv/olivetin/olivetin.env`** (`0600`) and are injected into `/etc/OliveTin/config.yaml` via `envsubst` during deployment.

### Layout

| Path | Role |
| :--- | :--- |
| `.../olivetin/config.yaml` | Tracked OliveTin template (binds `127.0.0.1:1337`, local auth + `exec:` + `regex:` IP validation) |
| `.../olivetin/olivetin.env.example` | Credentials template (`OLIVETIN_ADMIN_USER`, `OLIVETIN_ADMIN_PASSWORD_HASH`) |
| `.../olivetin/unban-ip.sh` | Unbans IP from CrowdSec (decisions + alerts), Fail2Ban, and scrubs `fail2ban-monitor` |
| `.../olivetin/list-banned.sh` | Displays current 24h widget IPs, CrowdSec decisions, and Fail2Ban active bans |
| `.../olivetin/sudoers-olivetin` | Narrow `NOPASSWD` sudoers rule for `/usr/local/bin/unban-ip.sh` and `list-banned.sh` |
| `.../olivetin/set-olivetin-password.sh` | Interactive Argon2id password setup/rotation script (writes `/srv/olivetin/olivetin.env` + deploys) |
| `.../olivetin/deploy-olivetin.sh` | Installs `.deb` if absent, creates `olivetin` user, renders config, deploys scripts/drop-in, restarts service |
| `/srv/olivetin/olivetin.env` | Runtime credentials file (`0600`, not in git) |

### Security Model

* **Network isolation:** OliveTin binds strictly to `127.0.0.1:1337` and is only reachable via Caddy's `access_policy_lan` (LAN, WireGuard, and Tailscale).
* **Native local auth:** `authRequireGuestsToLogin: true` with Argon2id hashed credentials and explicit `admin_acl` permissions (`defaultPermissions` are all `false`).
* **Least privilege:** A systemd drop-in (`/etc/systemd/system/OliveTin.service.d/override.conf`) runs `OliveTin.service` as the unprivileged `olivetin` system user.
* **Command safety:** Both actions use OliveTin's `exec:` array (never `shell:`), strict regex validation for the IP argument, and root-owned scripts under `/usr/local/bin/` with a narrow `/etc/sudoers.d/olivetin-unban` rule.

### Deployment Strategy

> **Prerequisite:** Node must be bootstrapped via the [reverse-proxy Master Guide](../../deployment.md) so `/opt/homelab-repo` is present and syncing.

1. **First-time setup (or password rotation)**:
   ```bash
   sudo /opt/homelab-repo/nodes/reverse-proxy/services/olivetin/set-olivetin-password.sh
   ```
   This prompts for a username and password privately, writes the Argon2id hash to `/srv/olivetin/olivetin.env` (`0600`), and runs `deploy-olivetin.sh`.

2. **Subsequent config-only deploys**:
   ```bash
   sudo /opt/homelab-repo/nodes/reverse-proxy/services/olivetin/deploy-olivetin.sh
   ```

3. **Verify service status**:
   ```bash
   systemctl status OliveTin.service
   ```
