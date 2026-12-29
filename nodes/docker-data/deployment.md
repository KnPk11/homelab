# Docker data

VM 114 on pve2 is a Debian 13 full clone of template 9000. Use 4 host CPU cores, 8 GiB RAM, one 64 GiB local-lvm disk, startup order 4 and DHCP on eth0 (BC:24:11:7D:72:9C reserved at 192.168.50.82). Confirm Cloud-Init identity and SSH fingerprint after reboot. Use debian with sudo and `sync-nodes docker-data`.

## Dormant data

Leave all pipelines stopped. VM 100 retains its original files. The cold copy includes /srv/airflow, /srv/dbt and /opt/de-portfolio including local files. Preserve symlinks. Both runtime dbt profile links point directly to nodes/docker-data/services/dbt/profiles.yml. Keep symbolic links outside Git because Portainer rejects repositories containing them. The definitions at revision 50fafc2 are the rollback reference. No Kafka state was found.

Preserve Docker volume `airflow_airflow-db-volume` (PostgreSQL 13) and the matching Fernet key together. Never prune volumes. For recovery, snapshot first, work on a volume copy and migrate via logical dump before upgrading the database. Check credentials against runtime, pin compatible images and review mounts, Docker socket access, GID and listeners. Keep backup and media DAGs paused. No application ingress is authorised. For rollback stop destination writers and reconcile changes before using the originals.

## Dormant Compose projects

Use the Git paths below for Portainer custom templates on the Docker Standalone environment. Choose the main branch and leave automatic updates off. Saving a template is safe while the data stays offline. Deploy only after recovery checks.

| Project | Repository path | Before activation |
| --- | --- | --- |
| Airflow | `nodes/docker-data/services/airflow/docker-compose.yml` | Restore into the separate external volume `airflow-restored`. Choose compatible PostgreSQL and Redis digests, set a URL-safe database password and check the Docker group ID. |
| dbt | `nodes/docker-data/services/dbt/docker-compose.yml` | Select the BigQuery image digest. Set up the runtime environment and run the profile renderer. Check the DAG uses the same image and mounts. |
| Kafka | `nodes/docker-data/services/kafka/docker-compose.yml` | Select a compatible KRaft digest. Attach consumers to the project network at kafka:29092. The host listener is loopback only. |

Use complete `sha256:…` values for `POSTGRES_DIGEST`, `REDIS_DIGEST`, `DBT_DIGEST` and `KAFKA_DIGEST`. The guards prevent accidental use of unreviewed images. Verify the target PostgreSQL data directory before choosing a major release. Build the local Airflow image from the service directory before use. The worker alone has Docker socket access, which grants host-level privileges. Check `getent group docker` for `DOCKER_GID`. Review existing DAG schedules before starting the scheduler. Flower is an optional profile. Keep the old database volume detached.

## Credential recovery

The Airflow and dbt directories each contain `runtime.sops.json` encrypted for VM 114 and Master Admin. Each decrypted field is a base64 encoding of the exact runtime file at that relative path beneath the service directory. Preserve trailing bytes. Keep VM 100 ciphertext for rollback. No dbt environment file existed at capture.

For recovery, decrypt as root on VM 114 into a private staging directory, never to the console. For example, from the service directory with Bash and a restrictive umask, recover one Airflow file into a fresh directory.

```bash
set -eo pipefail
umask 077
stage=$(mktemp -d /run/airflow-restore.XXXXXX)
sops -d runtime.sops.json | jq -er '.[ ".env" ]' | base64 --decode > "$stage/airflow.env"
```

Repeat with the required relative key and a distinct staged filename. Verify ownership and access for the container UID before installing files. Avoid writing through the old dbt symlink. The renderer uses a private rendered directory.

## Enrolment

Generate a unique age identity as root (0600) and register the public recipient with Master Admin. Keep existing runtime credentials private. Include VM 114 in the 04:20 pbs-linux job. Check the guest agent, Pulse and independent restore before retiring any copy.

Apply only the VM 114 rules from shared/proxmox/firewall.sh. With console access and a timed UFW rollback, run scripts/ufw.sh then scripts/maintenance.sh as root before creating containers. Only VM 100 may reach the Portainer agent on TCP 9001. Use services/portainer-agent/docker-compose.yml and register the endpoint from VM 100.

Use the shared auth-ship, web-compromise-watch and ssh-doorbell rollouts with `--hosts docker-data`. Supply /srv/homelab-watch/telegram.env as root (0600). Deploy weekly-sweep with `--checks reboot,disk` and disk-watch. Verify timers after reboot.
