# Docker Critical

> [!NOTE]
> #Docker #Proxmox #Firewall

VM 113 on `pve2` uses the [reserved address and startup order](../pve2/deployment.md#guest-startup-order) and [guest policy](../../shared/proxmox/firewall.sh). Use SSH as `debian` and `sync-nodes docker-critical` from ai-tools.

## SOPS enrolment

Use the fleet SOPS binary (3.9.4 at provisioning) and Debian's `age` package. Generate the identity once on the guest as root with `age-keygen -o /root/.config/sops/age/keys.txt` in a root-only directory. Keep the file at mode `0600`. Never put the identity in the template or Git.

Register only the public recipient alongside Master Admin in [the SOPS creation rules](../../.sops.yaml). Test with a disposable value encrypted for the destination path. Run decryption as root on the guest. Changing creation rules leaves existing ciphertext unchanged. At migration, encrypt destination copies for VM 113 and keep VM 100's originals available for rollback.

## Guest firewall

Install UFW and nftables. Verify that eth0 has the reserved address, review existing allows with `sudo ufw show added` and keep a Proxmox console available. For first activation from an inactive UFW installation, schedule a timed `ufw --force disable` on the guest. Run the following after GitOps synchronisation.

```bash
sudo /opt/homelab-repo/nodes/docker-critical/scripts/ufw.sh
sudo nft list table inet docker_critical
sudo systemctl show docker -p ExecStartPre
```

Check fresh SSH from ai-tools and via the VPN before cancelling the timer. The timer covers host input only. Docker loads the forwarding policy before each daemon start. The separate nftables table checks the original published port after destination NAT and drops other new forwards from eth0 before Docker can accept them. Keep the interface name and trusted sources aligned with Proxmox. Never flush the whole ruleset. Recheck the live table after firewall changes.

## Cutover and retirement on VM 100

Keep the source routes until each service has passed its own cutover checks. Stop the old writers before starting the new ones. Preserve the source data and prevent the old containers from restarting automatically.

- [ ] **Vaultwarden** — Switch Caddy to VM 113 and verify login, sync and attachments. Remove the old TCP 9103 publication and any dedicated allows on VM 100. Keep shared Caddy access for other applications. Check from Caddy that the old endpoint is closed and the new endpoint works.
- [ ] **Anytype** — Update MikroTik TCP and UDP forwards and client endpoints. Verify sync and file access over LAN and remote connections. Remove the old port publications, both Anytype UFW rules in [the source script](../docker-services/scripts/ufw.sh) and the live UFW allows. Remove only VM 100's `GROUP anytype-pub` membership in [the generator](../../shared/proxmox/firewall.sh). VM 113 still needs the group.
- [ ] Deploy the revised rules through GitOps. Check Docker port mappings, listening sockets, firewall rules and router targets. Test the old and new endpoints from the intended networks, including UDP. Broad trusted-source rules can still permit traffic, so confirm the old listeners are gone.
- [ ] For rollback, stop destination writes and reconcile any new data before restoring source publications, firewall rules and routing. Keep only one active writer.

## Monitoring

Pulse tracks VM 113 as `pve2:pve2:113`. Compare the root filesystem with `qm guest cmd 113 get-fsinfo` on pve2. The guest defaults trigger at 90% disk usage and clear at 85%. Keep this independent check available if the guest stops reporting.

Run the shared auth-ship, SSH Doorbell and web-compromise-watch rollouts from ai-tools with `--hosts docker-critical`. Check the auth heartbeat on syslog before adding the host to the silent-host watch. Supply the existing Homelab Watch credentials at runtime under `/srv/homelab-watch/telegram.env` as root with mode `0600`. SSH Doorbell adds a PAM login notification.

On the guest, install the weekly sweep and disk timer after GitOps synchronisation.

```bash
cd /opt/homelab-repo
sudo shared/observability/weekly-sweep/deploy.sh --checks reboot,disk
sudo shared/observability/disk-watch/deploy.sh
```

The five-minute check warns once at 75%, repeats daily at 85% and hourly at 92%. Less than 4 GiB available also counts as critical. A fall of at least 5 GiB from the past hour’s peak available space counts as high. Recovery requires usage below 70% and both additional conditions clear. Telegram must acknowledge delivery before the new alert state is saved. Test transitions with synthetic inputs, never by filling the live disk.

## Maintenance

On the empty VM run `sudo /opt/homelab-repo/nodes/docker-critical/scripts/maintenance.sh`. This validates merged Docker settings before restarting the daemon. New containers use Docker's local driver with three 20 MB files unless Compose specifies its own logging configuration. Anytype defines its own limits. The journal has a 500 MB cap. Debian's existing TRIM timer handles the root disk.

The Sunday 03:30 Europe/London timer prunes unused images and build cache older than seven days. Image age counts from creation, so an old image may qualify immediately after replacement. For local builds set the image label `homelab.keep=true` to retain a rollback image. A tag alone does not protect it. The jobs leave stopped containers and volumes intact. Check `journalctl -u docker-prune.service` after a run.

## Portainer Agent

The [agent](services/portainer-agent/docker-compose.yml) gives the existing Portainer server on VM 100 administrative control of this Docker engine. Keep both versions aligned. Only VM 100 may reach TCP 9001 through the Proxmox, UFW and Docker forwarding policies. The agent uses the Docker socket and volume directory. Host filesystem management is disabled.

After applying those policies, run `sudo docker compose -f /opt/homelab-repo/nodes/docker-critical/services/portainer-agent/docker-compose.yml up -d`. In Portainer select **Environments → Add environment → Docker Standalone → Agent**. Use `docker-critical` and `192.168.50.83:9001` without a protocol. Connect and check the environment is up. If the agent times out before first registration, restart the agent and retry. Preserve access from the management server when retiring the source application ports.
