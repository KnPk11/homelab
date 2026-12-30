# OliveTin Deployment Notes

Lightweight bare-metal web console on **`reverse-proxy`** (`127.0.0.1:1337`, proxied by Caddy at `https://ctrl.<domain>` behind `access_policy_lan`) for quickly viewing banned IPs, unbanning them across CrowdSec and Fail2Ban, and scrubbing them from the public `banned.<domain>` widget.

Secrets (admin username and Argon2id password hash) live outside Git under **`/srv/olivetin/olivetin.env`** (`0600`) and are injected into `/etc/OliveTin/config.yaml` via `envsubst` during deployment.

### Layout

| Path | Role |
| :--- | :--- |
| `.../olivetin/config.yaml` | Tracked OliveTin template (binds `127.0.0.1:1337`, local auth + `exec:` + `regex:` IP validation) |
| `.../olivetin/olivetin.env` | SOPS `age`-encrypted admin credentials (Master Admin + `reverse-proxy` node key) |
| `.../olivetin/olivetin.env.example` | Credentials template (`OLIVETIN_ADMIN_USER`, `OLIVETIN_ADMIN_PASSWORD_HASH`) |
| `.../olivetin/unban-ip.sh` | Unbans IP from CrowdSec decisions and Fail2Ban, and scrubs `fail2ban-monitor` |
| `.../olivetin/list-banned.sh` | Displays current 24h widget IPs, CrowdSec decisions, and Fail2Ban active bans |
| `.../olivetin/sudoers-olivetin` | Narrow `NOPASSWD` sudoers rule for `/usr/local/bin/unban-ip.sh` and `list-banned.sh` |
| `.../olivetin/set-olivetin-password.sh` | Interactive Argon2id password setup/rotation script (writes `/srv/olivetin/olivetin.env` + deploys) |
| `.../olivetin/deploy-olivetin.sh` | Installs `.deb` if absent, decrypts SOPS env if needed, creates `olivetin` user, renders config, restarts service |
| `/srv/olivetin/olivetin.env` | Runtime decrypted credentials file (`0600`, not in git) |

### Architecture & Security Reference

See [OliveTin Setup](../../../../docs/02_Services/olivetin/setup.md) and [OliveTin Security Model](../../../../docs/02_Services/olivetin/security.md) for the sanitised architecture and defence-in-depth notes.

### Deployment Strategy

> **Prerequisite:** Node must be bootstrapped via the [reverse-proxy Master Guide](../../deployment.md) so `/opt/dev/homelab_repo` is present and syncing, and the node `age` key is installed at `/root/.config/sops/age/keys.txt`.

1. **Standard deploy / disaster recovery rebuild** (auto-decrypts `olivetin.env` via SOPS if `/srv/olivetin/olivetin.env` is absent):
   ```bash
   sudo /opt/dev/homelab_repo/nodes/reverse-proxy/services/olivetin/deploy-olivetin.sh
   ```

2. **Rotate admin password** (and then re-encrypt `olivetin.env` with SOPS before committing):
   ```bash
   sudo /opt/dev/homelab_repo/nodes/reverse-proxy/services/olivetin/set-olivetin-password.sh
   ```

3. **Verify service status**:
   ```bash
   systemctl status OliveTin.service
   ```
