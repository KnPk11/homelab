# Docker Critical

> [!NOTE]
> #Docker #Proxmox #Firewall

VM 113 on `pve2` uses the [reserved address and startup order](../pve2/deployment.md#guest-startup-order) and [guest policy](../../shared/proxmox/113.fw). Use SSH as `debian` and `sync-nodes docker-critical` from ai-tools.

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
