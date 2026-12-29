# Docker data

VM 114 on pve2 is a Debian 13 full clone of template 9000. Use 4 host CPU cores, 8 GiB RAM, one 64 GiB local-lvm disk, startup order 4 and DHCP on eth0 (BC:24:11:7D:72:9C reserved at 192.168.50.82). Confirm Cloud-Init identity and SSH fingerprint after reboot. Use debian with sudo and `sync-nodes docker-data`.

## Dormant data

Leave all pipelines stopped. VM 100 retains its original files. The cold copy includes /srv/airflow, /srv/dbt and /opt/de-portfolio including local files. Preserve symlinks. The dbt profile still references the VM 100 Git tree. The original definitions remain under nodes/docker-services/services at revision 50fafc2. No Kafka state was found.

Preserve Docker volume `airflow_airflow-db-volume` (PostgreSQL 13) and the matching Fernet key together. Never prune volumes. For recovery, snapshot first, work on a volume copy and migrate via logical dump before upgrading the database. Check credentials against runtime, pin compatible images and review mounts, Docker socket access, GID and listeners. Keep backup and media DAGs paused. No application ingress is authorised. For rollback stop destination writers and reconcile changes before using the originals.

## Enrolment

Generate a unique age identity as root (0600) and register the public recipient with Master Admin. Keep existing runtime credentials private. Include VM 114 in the 04:20 pbs-linux job. Check the guest agent, Pulse and independent restore before retiring any copy.

Apply only the VM 114 rules from shared/proxmox/firewall.sh. With console access and a timed UFW rollback, run scripts/ufw.sh then scripts/maintenance.sh as root before creating containers. Only VM 100 may reach the Portainer agent on TCP 9001. Use services/portainer-agent/docker-compose.yml and register the endpoint from VM 100.

Use the shared auth-ship, web-compromise-watch and ssh-doorbell rollouts with `--hosts docker-data`. Supply /srv/homelab-watch/telegram.env as root (0600). Deploy weekly-sweep with `--checks reboot,disk` and disk-watch. Verify timers after reboot.
