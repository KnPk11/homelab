# Docker Critical

> [!NOTE]
> #Docker #Proxmox #Firewall

VM 113 on `pve2` uses the [reserved address and startup order](../pve2/deployment.md#guest-startup-order) and [guest policy](../../shared/proxmox/firewall.sh). Use SSH as `debian` and `sync-nodes docker-critical` from ai-tools.

Use the [emergency console access procedure](../../docs/00_Infrastructure/proxmox/provisioning/debian-vm.md#2-configure-emergency-console-access) after cloning. SSH uses keys and the `debian` password is locked. Keep the recovery copy accessible offline because this VM hosts Vaultwarden.

## SOPS enrolment

Use the fleet SOPS binary (3.9.4 at provisioning) and Debian's `age` package. Generate the identity once on the guest as root with `age-keygen -o /root/.config/sops/age/keys.txt` in a root-only directory. Keep the file at mode `0600`. Never put the identity in the template or Git.

Register only the public recipient alongside Master Admin in [the SOPS creation rules](../../.sops.yaml). Test with a disposable value encrypted for the destination path. Run decryption as root on the guest. Changing creation rules leaves existing ciphertext unchanged.

## Guest firewall

Install UFW and nftables. Verify that eth0 has the reserved address, review existing allows with `sudo ufw show added` and keep a Proxmox console available. For first activation from an inactive UFW installation, schedule a timed `ufw --force disable` on the guest. Run the following after GitOps synchronisation.

```bash
sudo /opt/dev/homelab_repo/nodes/docker-critical/scripts/ufw.sh
sudo nft list table inet docker_critical
sudo systemctl show docker -p ExecStartPre
```

Check fresh SSH from ai-tools and via the VPN before cancelling the timer. The timer covers host input only. Docker loads the forwarding policy before each daemon start. The separate nftables table checks the original published port after destination NAT and drops other new forwards from eth0 before Docker can accept them. Keep the interface name and trusted sources aligned with Proxmox. Never flush the whole ruleset. Recheck the live table after firewall changes.

## Monitoring

Pulse tracks VM 113 as `pve2:pve2:113`. Compare the root filesystem with `qm guest cmd 113 get-fsinfo` on pve2. The guest defaults trigger at 90% disk usage and clear at 85%. Keep this independent check available if the guest stops reporting.

Run the shared auth-ship, SSH Doorbell and web-compromise-watch rollouts from ai-tools with `--hosts docker-critical`. Check the auth heartbeat on syslog before adding the host to the silent-host watch. Supply the existing Homelab Watch credentials at runtime under `/srv/homelab-watch/telegram.env` as root with mode `0600`. SSH Doorbell adds a PAM login notification.

On the guest, install the weekly sweep and disk timer after GitOps synchronisation.

```bash
cd /opt/dev/homelab_repo
sudo shared/observability/weekly-sweep/deploy.sh --checks reboot,disk
sudo shared/observability/disk-watch/deploy.sh
```

The five-minute check warns once at 75%, repeats daily at 85% and hourly at 92%. Less than 4 GiB available also counts as critical. A fall of at least 5 GiB from the past hour’s peak available space counts as high. Recovery requires usage below 70% and both additional conditions clear. Telegram must acknowledge delivery before the new alert state is saved. Test transitions with synthetic inputs, never by filling the live disk.

## Maintenance

On the empty VM run `sudo /opt/dev/homelab_repo/nodes/docker-critical/scripts/maintenance.sh`. This validates merged Docker settings before restarting the daemon. New containers use Docker's local driver with three 20 MB files unless Compose specifies its own logging configuration. Anytype defines its own limits. Use the [shared journal limits](../docker-services/deployment.md#system-journal) on a running host. Debian's existing TRIM timer handles the root disk.

The Sunday 03:30 Europe/London timer prunes unused images and build cache older than seven days. Image age counts from creation, so an old image may qualify immediately after replacement. For local builds set the image label `homelab.keep=true` to retain a rollback image. A tag alone does not protect it. The jobs leave stopped containers and volumes intact. Check `journalctl -u docker-prune.service` after a run.

## Portainer Agent

The [agent](services/portainer-agent/docker-compose.yml) gives the existing Portainer server on VM 100 administrative control of this Docker engine. Keep both versions aligned. Only VM 100 may reach TCP 9001 through the Proxmox, UFW and Docker forwarding policies. The agent uses the Docker socket and volume directory. Host filesystem management is disabled.

After applying those policies, run `sudo docker compose -f /opt/dev/homelab_repo/nodes/docker-critical/services/portainer-agent/docker-compose.yml up -d`. In Portainer select **Environments → Add environment → Docker Standalone → Agent**. Use `docker-critical` and `192.168.50.83:9001` without a protocol. Connect and check the environment is up. If the agent times out before first registration, restart the agent and retry. Preserve access from the management server when retiring the source application ports.

## Docker Socket Proxy (WUD)

The read-only [socket proxy](services/docker-socket-proxy/docker-compose.yml) lets What's Up Docker on VM 100 (`192.168.50.95`) inspect container images and events without exposing Docker write access (`POST=0`, `CONTAINERS=1`, `IMAGES=1`, `INFO=1`, `EVENTS=1`). Only VM 100 may reach TCP 2375 across Proxmox (`113.fw`), UFW, and `docker-ingress.nft`.

```bash
sudo docker compose -f /opt/dev/homelab_repo/nodes/docker-critical/services/docker-socket-proxy/docker-compose.yml up -d
```

## GitHub archives

[GitHub Backup](services/github-backup/deployment.md) runs Gickup daily at 03:00 UTC with up to ten minutes of jitter. It publishes encrypted archives to the dedicated GitHub export. Check both backup timers after NAS changes.

## Gitea

Use the [Gitea runbook](services/gitea/deployment.md) for the pinned image, SOPS and encrypted archive timer. Caddy reaches TCP 3000. The shared Git alias uses the built-in SSH listener on TCP 2222. Verify both paths and retain the original SSH host keys.

## Vaultwarden

Caddy forwards to `192.168.50.83:9103`. Only Caddy may reach this port. The [Compose project](services/vaultwarden/docker-compose.yml) uses a dedicated bridge. Update the release tag and digest together.

Restore the whole `/srv/vaultwarden` tree from VM 113's PBS backup, including attachments, the signing key and SQLite sidecars. The VM 113 SOPS copies cover the environment and admin token only.

When rebuilding credentials from Git, use the encrypted files under `nodes/docker-critical/services/vaultwarden/`. Install the decrypted admin token as UID 1000 and the runtime environment file as root, both with mode `0600`. The stored environment supplies `VAULTWARDEN_DOMAIN` as a hostname. Compose derives the HTTPS URL from this hostname.

### Portainer management

Use the `docker-critical` environment and stack name `vaultwarden`. The Git source is the homelab repository on `refs/heads/main`, with Compose path `nodes/docker-critical/services/vaultwarden/docker-compose.yml`. Set only `VAULTWARDEN_DOMAIN` in the stack environment to the existing hostname. The admin token stays on the guest. Keep automatic updates disabled. Review Git changes before pulling and redeploying.

For CLI recovery only, first ensure Portainer has relinquished control and no other Vaultwarden writer is running. Preserve the current /srv tree. Explicitly use the runtime environment to avoid interpolating the encrypted Git file.

```bash
cd /opt/dev/homelab_repo/nodes/docker-critical/services/vaultwarden
sudo docker compose --env-file /srv/vaultwarden/.env config -q
sudo docker compose --env-file /srv/vaultwarden/.env up -d --pull never --no-build
sudo docker exec vaultwarden /healthcheck.sh
```

Check the proxy, client sync and attachment retrieval. For a management rollback use current VM 113 data. Restore snapshots in isolation to avoid reverting Anytype or discarding newer writes.

If the Caddy security module rejects a live reload, validate the configuration before a controlled restart. This briefly interrupts other proxied connections.

## Anytype

VM 113 uses CPU type `host` for AVX. Keep the [upstream checkout and override](services/anytype/README.md) together. MikroTik forwards TCP 1001–1006 and UDP 1011–1016 to VM 113.

Use `/srv/anytype-sync-logic/etc/client.yml` from docker-critical. Keep the direct LAN address `192.168.50.83` in the client configuration because the shared domain resolves to Caddy internally.

Restore both `/srv/anytype` and `/srv/anytype-sync-logic` from the same recovery point. Preserve the existing network ID, signing key, accounts, Garage objects, MongoDB and Redis. See the [credential recovery notes](services/anytype/README.md#credential-recovery) for the current Garage configuration.
