# Weekly 10-minute sweep

Each scheduled run atomically records its Unix timestamp and severity labels in `/var/lib/weekly-sweep/latest` for the audit collector. Dry runs leave the saved result intact.

Deterministic Sunday timer. **No LLM.** Telegram uses bold severity labels and a next step. Run `weekly-sweep --test` to send a labelled example without running checks or updating history.

- 🔴 **RED** — broken control (CrowdSec down, new WAN dstnat, planted file gone, local disk ≥ 95%). Skip monthly AI until empty.
- 🟠 **AMBER** — maintenance (reboot-required, expected dstnat unpublished, local disk ≥ 85%). Monthly AI can still run.
- 🟢 **green** — silent.

Host lists live **here**, not in `nodes/*/deployment.md`. Same idea as the [SSH doorbell](../ssh-doorbell/deployment.md). Pointer from [universal node bootstrap](../../../docs/00_Infrastructure/universal-node-bootstrap.md) §5.

| Check | Where | What |
| :--- | :--- | :--- |
| Reboot | every Linux sweep host except `syslog` | `/var/run/reboot-required` and `needrestart` kernel stale if installed |
| Disk | every Linux sweep host except `syslog` | local filesystems (excluding `/boot*` and `/etc/pve`) ≥ `DISK_WARN_PCT` (`85%`, AMBER) or ≥ `DISK_CRIT_PCT` (`95%`, RED) |
| CrowdSec | `reverse-proxy` | unit active; `mikrotik-bouncer` + `firewall-bouncer` present and not revoked |
| DSTNAT | `ai-tools` via `svc_backup` job key | enabled WAN dstnat matches host-local `/var/lib/weekly-sweep/dstnat.ports`; WG listen-port from `/etc/default/weekly-sweep` |
| Planted files | hosts that have a local expected-path list | `test -e` only. List is mode `600` under `/var/lib/weekly-sweep/` (not in git) |

`syslog` has no planted-file list, so it has no timer.

| Host | Checks |
| :--- | :--- |
| `ai-tools` | dstnat, reboot, disk |
| `pve1` | reboot, disk, planted files |
| `pve2` | reboot, disk |
| `reverse-proxy` | reboot, disk, crowdsec, planted files |
| `docker-services` | reboot, disk, planted files |
| `docker-critical` | reboot, disk |
| `docker-data` | reboot, disk |
| `dns`, `k8s`, `lab-vm`, `media-workbench`, `nas`, `ops`, `pbs`, `pulse`, `scratch-pc`, `vpns` | reboot, disk, planted files |

A [separate five-minute check](../disk-watch/deployment.md) covers `docker-critical`, `docker-data`, `docker-services`, `lab-vm` and `media-workbench`.

Timers run **on each box**. They do not use God Mode (`ai-key-unlock`). DSTNAT uses `~/.ssh/id_ed25519_mt_ro` like MikroTik capture.

```bash
# from ai-tools, God Mode unlocked (rollout SSH + expected-path copy only)
/opt/dev/homelab_repo/shared/observability/weekly-sweep/rollout.sh
weekly-sweep --dry-run
systemctl start weekly-sweep.service
```

`OnCalendar=Sun 07:00` (local), `Persistent=true`. Telegram env is `/etc/ssh/telegram.env`.

Intended WAN ports live only on **ai-tools**: `/var/lib/weekly-sweep/dstnat.ports`. Git holds `dstnat.ports.example` (80/443 as a format sample). Do not put the real list in the repo. `deploy.sh` will not overwrite an existing host file.

Rollout copies a per-host expected-path list from a map that stays on ai-tools (not in git). Telegram says how many files are missing, not the paths (journal on the host has them).
