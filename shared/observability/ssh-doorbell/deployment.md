# SSH doorbell (all SSH hosts)

> [!NOTE]
> #Security #Telegram #SSH #PAM

Successful `sshd` login → Homelab Watch. `session optional` on `/etc/pam.d/sshd` only.

**Where it belongs:** every inventory Linux box that has SSH, including `scratch-pc` (weakest workstation). Skip Windows. Do not put this in `common-session` (sudo would fire).

| Host | Why |
| :--- | :--- |
| `pve1` | Primary hypervisor |
| `pve2` | Secondary hypervisor |
| `reverse-proxy` | Internet-facing LXC |
| `docker-services` | App VM |
| `nas` | Storage |
| `lab-vm` | OpenClaw |
| `ai-tools` | Admin / keys |
| `dns` | AdGuard |
| `pulse` | Infra monitor |
| `vpns` | VPN LXC |
| `pbs` | Backups |
| `k8s` | k3s |
| `scratch-pc` | Least-trusted workstation — still has SSH |
| `syslog` | Off-box auth logs |
| `ops` | Operations & automation LXC |
| `media-workbench` | Public Copyparty & sys-stats LXC |

Logic lives only here. **Do not copy this into `nodes/`.** `rollout.sh` loops `DEFAULT_HOSTS` (the table above) and runs `deploy.sh` on each box — that creates `/usr/local/sbin/ssh-telegram-notify` → this directory in the clone. New machine: add it to `DEFAULT_HOSTS` in `rollout.sh`.

```bash
# All inventory Linux SSH hosts (from ai-tools, God Mode key loaded):
sudo /opt/dev/homelab_repo/shared/observability/ssh-doorbell/rollout.sh

# Subset:
sudo /opt/dev/homelab_repo/shared/observability/ssh-doorbell/rollout.sh --hosts scratch-pc,dns

# Single node (already pulled):
sudo /opt/dev/homelab_repo/shared/observability/ssh-doorbell/deploy.sh
```

Telegram secret stays runtime (`/etc/ssh/telegram.env` or `/srv/homelab-watch/telegram.env`). The SOPS-encrypted `telegram.env` in this directory is canonical restore material (decrypt to `/etc/ssh/telegram.env` with mode `600` when bootstrapping a host).

**Message shape:** known LAN (`192.168.50.0/24`, `192.168.88.0/24`) and VPN (`10.5.0.0/24` WireGuard, `100.64.0.0/10` Tailscale) send one line prefixed `🏠`. Anything else (WAN, odd RFC1918, IPv6, empty `PAM_RHOST`) keeps the multiline block prefixed `🚨`. No local timestamp — Telegram already stamps the message. Optional reverse-DNS label on compact lines if AdGuard has a name (DHCP reservations). CIDRs match CrowdSec `my-trusted-ips` / UFW; edit `ssh-telegram-notify` if a range moves. Does not query MikroTik from PAM.
