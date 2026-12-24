# OliveTin Setup

> [!NOTE]
> #OliveTin #Security #ReverseProxy #Native #CrowdSec #Fail2Ban

## 1. Description

OliveTin is a lightweight, single-binary web interface for executing predefined, tightly scoped administrative commands from a browser or mobile device. In this infrastructure, it provides a self-service unban console for viewing banned IPs, clearing accidental lockouts across CrowdSec and Fail2Ban, and scrubbing removed IPs from the public banned-IPs widget.

## 2. Architecture & Network

- **Host Node**: `reverse-proxy` (`[REVERSE-PROXY-IP]`), co-located natively with CrowdSec, Fail2Ban, `fail2ban-monitor`, and Caddy so no cross-host SSH keys or container socket mounts are required.
- **Deployment**: Bare-metal `.deb` package managed via `OliveTin.service` with a systemd drop-in running under an unprivileged `olivetin` system user.
- **Listener**: Bound strictly to loopback (`127.0.0.1:1337`).
- **Reverse Proxy**: Exposed by Caddy at an opaque subdomain (`https://ctrl.[DOMAIN]`) behind `access_policy_lan` (LAN, WireGuard, and Tailscale subnets only; WAN receives HTTP `403`).

## 3. Actions & Workflow

OliveTin exposes two predefined actions backed by root-owned scripts under `/usr/local/bin/`:

| Action | Purpose |
| :--- | :--- |
| **List Banned IPs** | Displays IPs currently visible on the rolling 24-hour public widget, active CrowdSec decisions, and active Fail2Ban bans. |
| **Unban & Scrub IP** | Validates the submitted IPv4/IPv6 address, deletes active CrowdSec decisions (leaving alert rows intact so firewall and router bouncers receive stream deletions cleanly), unbans across all Fail2Ban jails, and invokes `fail2ban_bans.py --scrub` so existing alerts and log entries cannot re-populate the public widget. |

## 4. Storage, Secrets & Persistence

| Path | Purpose | Management |
| :--- | :--- | :--- |
| `/srv/olivetin/olivetin.env` | Runtime admin username and Argon2id password hash (mode `0600`) | SOPS `age`-encrypted in GitOps; decrypted at deploy time or rotated via `set-olivetin-password.sh` |
| `/etc/OliveTin/config.yaml` | Rendered runtime configuration (mode `0640`, `root:olivetin`) | Generated via `envsubst` by `deploy-olivetin.sh` |
| `/etc/OliveTin/sessions.yaml` | Persistent login sessions across restarts (mode `0600`, `olivetin:olivetin`) | Host runtime state (not tracked in Git) |
| `/var/lib/olivetin` | Working directory for the unprivileged service user (mode `0750`) | Host runtime state |

## 5. Verification

After deploying on the ingress host:

1. **Service & binding check**

   Confirm `OliveTin.service` is active under the `olivetin` user and bound strictly to `127.0.0.1:1337`:

   ```bash
   systemctl is-active OliveTin
   ps -eo user,cmd | grep '[O]liveTin'
   ss -tulpn | grep 1337
   ```

2. **Least-privilege check**

   Verify the `olivetin` user can execute the approved scripts without a password and is denied arbitrary commands:

   ```bash
   su -s /bin/sh olivetin -c "sudo -n /usr/local/bin/list-banned.sh"
   su -s /bin/sh olivetin -c "sudo -n /usr/bin/id"   # Must fail: password required
   ```

3. **Reverse-proxy & auth check**

   Confirm `https://ctrl.[DOMAIN]` returns `HTTP/2 200` with a valid TLS certificate over LAN/VPN and prompts for local login before displaying or executing actions.
