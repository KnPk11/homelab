# Docker data

VM 114 on pve2 is a Debian 13 full clone of template 9000. Use 4 host CPU cores, 6 GiB RAM, one 64 GiB local-lvm disk, startup order 4 and DHCP on eth0 (BC:24:11:7D:72:9C reserved at 192.168.50.82). Confirm Cloud-Init identity and SSH fingerprint after reboot. Use debian with sudo and `sync-nodes docker-data`.

Use the [emergency console access procedure](../../docs/00_Infrastructure/proxmox/provisioning/debian-vm.md#2-configure-emergency-console-access) after cloning. SSH uses keys and the `debian` password is locked.

## Persistent data

Keep `/srv/airflow`, `/srv/dbt` and `/opt/dev/de-portfolio` together with their local files and symlinks. Both dbt profile links point to `nodes/docker-data/services/dbt/profiles.yml`. Keep symlinks outside the Portainer Git repository.

| Volume | Contents |
| --- | --- |
| `airflow_pilot-pg16` | Live PostgreSQL 16 database `airflow` and fallback database `airflow_pilot_rollback` |
| `airflow_pilot-logs` | Airflow task logs |
| `kafka_kafka_data` | Kafka broker data |

Preserve the exact volume names across redeployments. The fallback database shares the live disk. Restore from PBS for disk loss. Recover PostgreSQL and its matching runtime credentials together.

Airflow mounts `/opt/dev/de-portfolio/airflow` read-only at `/opt/airflow/dags`. Review changes before syncing because Airflow executes Python when parsing paused DAGs. Check import errors and task dependencies before enabling schedules.

## Portainer deployment

Long-running services use `restart: unless-stopped`. Stop a stack in Portainer to keep it offline across reboots. Airflow init and the debug CLI inherit `restart: "no"` from the common configuration. Spark repeats its benchmark whenever it starts.

Use the Docker Standalone environment `docker-data` and the homelab repository on `refs/heads/main`. Create each stack from Git with the matching name and path below. Keep automatic updates off. Stop unused stacks in Portainer without removing volumes. Cloud credentials and the Docker socket remain disconnected.

| Stack | Repository path | Test scope |
| --- | --- | --- |
| kafka | `nodes/docker-data/services/kafka/docker-compose.yml` | Single KRaft broker, local listener on loopback 9092 and project listener at kafka:29092. Use synthetic events only. |
| dbt | `nodes/docker-data/services/dbt/docker-compose.yml` | Offline BigQuery project parse with a disposable working copy. No network or live profile. |
| airflow | `nodes/docker-data/services/airflow/docker-compose.yml` | Celery stack with PostgreSQL 16 metadata, Redis and no Docker socket. |
| spark | `nodes/docker-data/services/spark/docker-compose.yml` | Local PySpark, two cores and 2 GiB. No Kubernetes requirement, published ports or external network. |

Spark runs the portfolio benchmark on 10,000 synthetic records each time the container starts. A healthy status means that run completed. Check the container logs for the timing. Open the container console in Portainer to run another job, for example `/opt/spark/bin/spark-submit --master 'local[2]' --conf spark.ui.enabled=false /jobs/spark_benchmark.py 100000 2`. The job directory maps to the read-only Spark checkout in /opt/dev/de-portfolio. Treat /tmp as disposable. Stop the stack when finished. Distributed analytics and log mounts remain separate on [the K3s control plane](../k8s/deployment.md).

Kafka retention is 24 hours or 512 MiB per partition, subject to segment rotation. Check actual disk usage. On dbt, mount the portfolio project and `/srv/dbt/packages` read-only. The latter contains dbt-utils 1.3.0 at `dbt_utils` (commit `e164c645238ca98f21b2ecc558912b94b3d75a9f`). Run `dbt --no-version-check parse` in the Portainer console. The old profile renderer is reserved for future online work.

Set the Portainer stack variable `AIRFLOW_PUBLIC_URL` to the full HTTPS origin without a trailing slash. Only the API server joins the web bridge. Caddy alone reaches TCP 8094 through the VM firewall, UFW and Docker ingress filter. The existing WAN rate limit applies. Verify FAB login and denial of unauthenticated DAG requests. Use FAB authentication.

For a fresh Airflow database, create the credential parent with `sudo mkdir -p -m 0700 /srv/airflow/.secrets` and follow the [Airflow installation guide](../../docs/02_Services/airflow/setup.md#3-prepare-credentials). Run `prepare-pilot.py` once. It refuses to overwrite existing credentials. Preserve the resulting pilot directory under the Airflow runtime secrets with the live PG16 database. Use the pinned upstream Airflow 3.0.4 image. The init service should exit successfully. Check the scheduler, API, worker, triggerer and DAG processor separately.

## Credential recovery

The Airflow and dbt directories each contain `runtime.sops.json` encrypted for VM 114 and Master Admin. Each decrypted field is a base64 encoding of the exact runtime file at that relative path beneath the service directory. Preserve trailing bytes.

For recovery, decrypt as root on VM 114 into a private staging directory, never to the console. For example, from the service directory with Bash and a restrictive umask, recover one Airflow file into a fresh directory.

```bash
set -eo pipefail
umask 077
stage=$(mktemp -d /run/airflow-restore.XXXXXX)
sops -d runtime.sops.json | jq -er '.[ ".env" ]' | base64 --decode > "$stage/airflow.env"
```

Repeat with the required relative key and a distinct staged filename. Verify ownership and access for the container UID before installing files. Avoid writing through the old dbt symlink. The renderer uses a private rendered directory.

## Enrolment

On an existing VM, apply the [shared journal limits](../docker-services/deployment.md#system-journal) independently of Docker. Retire `90-size.conf` only if it contains just the previous 500M system and runtime limits.

Generate a unique age identity as root (0600) and register the public recipient with Master Admin. Keep existing runtime credentials private. Include VM 114 in the 04:20 pbs-linux job. Check the guest agent, Pulse and independent restore before retiring any copy.

Apply only the VM 114 rules from shared/proxmox/firewall.sh. With console access and a timed UFW rollback, run scripts/ufw.sh then scripts/maintenance.sh as root before creating containers. Only VM 100 may reach the Portainer agent on TCP 9001. Use services/portainer-agent/docker-compose.yml and register the endpoint from VM 100.

Use the shared auth-ship, web-compromise-watch and ssh-doorbell rollouts with `--hosts docker-data`. Supply /srv/homelab-watch/telegram.env as root (0600). Deploy weekly-sweep with `--checks reboot,disk` and disk-watch. Verify timers after reboot.
