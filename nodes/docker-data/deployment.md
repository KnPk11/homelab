# Docker data

VM 114 on pve2 is a Debian 13 full clone of template 9000. Use 4 host CPU cores, 8 GiB RAM, one 64 GiB local-lvm disk, startup order 4 and DHCP on eth0 (BC:24:11:7D:72:9C reserved at 192.168.50.82). Confirm Cloud-Init identity and SSH fingerprint after reboot. Use debian with sudo and `sync-nodes docker-data`.

Use the [emergency console access procedure](../../docs/00_Infrastructure/proxmox/provisioning/debian-vm.md#2-configure-emergency-console-access) after cloning. The local root password was set on 30 December 2026. SSH uses keys and the `debian` password is locked.

## Dormant data

Start stacks on demand. VM 100 source files have been retired. The cold copy includes /srv/airflow, /srv/dbt and /opt/dev/de-portfolio including local files. Preserve symlinks. Both runtime dbt profile links point directly to nodes/docker-data/services/dbt/profiles.yml. Keep symbolic links outside Git because Portainer rejects repositories containing them. The definitions at revision 50fafc2 are the rollback reference. No Kafka state was found.

Preserve Docker volume `airflow_airflow-db-volume` (PostgreSQL 13) and the matching Fernet key together. Never prune volumes. For recovery, snapshot first, work on a volume copy and migrate via logical dump before upgrading the database. Check credentials against runtime, pin compatible images and review mounts, Docker socket access, GID and listeners. Keep backup and media DAGs paused. Keep the archived database offline.

### Airflow metadata recovery

On 30 December 2026 the PG13 logical dump from a disposable volume copy replaced the empty pilot database. The live database is `airflow` in `airflow_pilot-pg16`. Both schemas matched Airflow 3.0.4. All 59 non-session tables matched before cutover. Old sessions were excluded. The five recovered DAGs were paused before restoring the read-only bind from `/opt/dev/de-portfolio/airflow` to `/opt/airflow/dags`. Compose requires the source directory to exist. Review changes before syncing the portfolio because Airflow executes Python during parsing even for paused DAGs. Verify zero import errors and five paused DAGs after deployment. Review runtime dependencies separately before enabling tasks. Historical task logs remain separate.

For rollback, stop the Airflow application containers and check for remaining database clients. From the maintenance database, rename the live database to a unique recovery name and rename `airflow_pilot_rollback` to `airflow` in one transaction. Restart the applications and verify login and health. Both databases share the PG16 volume. VM 114 snapshot `pre-airflow-history` is a separate short-term rollback point.

## Portainer deployment

Long-running services use `restart: unless-stopped`. Stop a stack in Portainer to keep it offline across reboots. Airflow init and the debug CLI inherit `restart: "no"` from the common configuration. Spark repeats its benchmark whenever it starts.

When migrating paths, check the saved Git revision for dbt and Spark before starting either stack. In Portainer, use **Pull and redeploy** from `main` if the saved Compose file still references the previous portfolio location. This starts the selected workload. Verify the project or job bind source under `/opt/dev/de-portfolio` before use.

Use the Docker Standalone environment `docker-data` and the homelab repository on `refs/heads/main`. Create each stack from Git with the matching name and path below. Keep automatic updates off. After testing, stop each stack in Portainer so that its definition remains available. Do not remove volumes. The Airflow DAG source is attached. Cloud credentials and the Docker socket remain disconnected.

| Stack | Repository path | Test scope |
| --- | --- | --- |
| kafka | `nodes/docker-data/services/kafka/docker-compose.yml` | Single KRaft broker, local listener on loopback 9092 and project listener at kafka:29092. Use synthetic events only. |
| dbt | `nodes/docker-data/services/dbt/docker-compose.yml` | Offline BigQuery project parse with a disposable working copy. No network or live profile. |
| airflow | `nodes/docker-data/services/airflow/docker-compose.yml` | Celery stack with restored PostgreSQL 16 metadata, Redis and no Docker socket. |
| spark | `nodes/docker-data/services/spark/docker-compose.yml` | Local PySpark, two cores and 2 GiB. No Kubernetes requirement, published ports or external network. |

Spark runs the portfolio benchmark on 10,000 synthetic records each time the container starts. A healthy status means that run completed. Check the container logs for the timing. Open the container console in Portainer to run another job, for example `/opt/spark/bin/spark-submit --master 'local[2]' --conf spark.ui.enabled=false /jobs/spark_benchmark.py 100000 2`. The job directory maps to the read-only Spark checkout in /opt/dev/de-portfolio. Treat /tmp as disposable. Stop the stack when finished. Distributed analytics and log mounts remain separate on [the K3s control plane](../k8s/deployment.md).

Kafka retention is 24 hours or 512 MiB per partition, subject to segment rotation. Check actual disk usage. On dbt, mount the portfolio project and `/srv/dbt/packages` read-only. The latter contains dbt-utils 1.3.0 at `dbt_utils` (commit `e164c645238ca98f21b2ecc558912b94b3d75a9f`). Run `dbt --no-version-check parse` in the Portainer console. The old profile renderer is reserved for future online work.

Set the Portainer stack variable `AIRFLOW_PUBLIC_URL` to the full HTTPS origin without a trailing slash. Only the API server joins the web bridge. Caddy alone reaches TCP 8094 through the VM firewall, UFW and Docker ingress filter. The existing WAN rate limit applies. Verify FAB login and denial of unauthenticated DAG requests. Use the historical FAB account. The temporary administrator exists only in the rollback database.

Before the first Airflow deployment, run `sudo /opt/dev/homelab_repo/nodes/docker-data/services/airflow/prepare-pilot.py` once. It refuses to overwrite existing credentials. Preserve the resulting pilot directory under the Airflow runtime secrets with the live PG16 database. Use the pinned upstream Airflow 3.0.4 image. The historical custom Dockerfile and recovery material are reserved for a later reactivation review. The init service should exit successfully. Check the scheduler, API, worker, triggerer and DAG processor separately. Do not substitute the PG13 volume or the archived keys.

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
