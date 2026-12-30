# Airflow

> [!NOTE]
> #Airflow #DataOrchestration #Analytics #DockerCompose #Python

## 1. Description

Airflow runs Python workflows (DAGs) on `docker-data`. Portainer deploys the [Compose stack](../../../nodes/docker-data/services/airflow/docker-compose.yml) from Git. PostgreSQL 16 stores accounts, DAG metadata and run history. Redis queues tasks for Celery workers. Caddy serves the web UI over HTTPS.

## 2. Prepare the host

Use the [Docker data runbook](../../../nodes/docker-data/deployment.md) to enrol the host in Portainer and configure its firewall. Run the following commands on `docker-data`. Keep the same shell for the CLI steps. Replace `https://airflow.example.com` with the actual HTTPS origin, without a trailing slash.

```bash
cd /opt/dev/homelab_repo/nodes/docker-data/services/airflow
export AIRFLOW_PUBLIC_URL=https://airflow.example.com
sudo env AIRFLOW_PUBLIC_URL="$AIRFLOW_PUBLIC_URL" docker compose -p airflow --profile debug config --quiet
sudo test -d /opt/dev/de-portfolio/airflow
sudo docker volume ls --filter name=airflow
```

The DAG directory must exist before deployment. If it is missing, check out the portfolio repository at `/opt/dev/de-portfolio`. Review the DAGs and local configuration before deployment. Airflow executes Python during parsing even when schedules are paused.

| Resource | Configuration |
| --- | --- |
| DAG source | `/opt/dev/de-portfolio/airflow` mounted read-only at `/opt/airflow/dags` |
| PostgreSQL data | `airflow_pilot-pg16` |
| Task logs | `airflow_pilot-logs` |
| Airflow processes | UID 50000, GID 0 |

Keep the stack name `airflow` so Compose uses the expected named volumes. The image runs under the UID and GID in Compose. Avoid recursive ownership changes to the project or runtime directories.

## 3. Prepare credentials

### Fresh installation

Only use this procedure with an empty database and no existing credentials. Create the private parent directory specified in the [host runbook](../../../nodes/docker-data/deployment.md#portainer-deployment), then run the [credential helper](../../../nodes/docker-data/services/airflow/prepare-pilot.py) once from the service directory.

```bash
sudo ./prepare-pilot.py
```

The helper generates the database password, Fernet key and JWT secret with the required ownership. It refuses to overwrite an existing credential directory. Back up the generated credentials securely before using the stack.

### Recovery or redeployment

Preserve the existing credentials and both named volumes. For a rebuild, restore the database and its matching credentials together before deploying. Follow the [credential recovery procedure](../../../nodes/docker-data/deployment.md#credential-recovery). Generating a new Fernet key can make stored connection passwords and variables unreadable.

## 4. Deploy through Portainer

1. Select **docker-data → Stacks → Add stack → Repository**.
2. Name the stack `airflow`. Select the homelab repository and reference `refs/heads/main`.
3. Set **Compose path** to `nodes/docker-data/services/airflow/docker-compose.yml`.
4. Under **Environment variables**, add `AIRFLOW_PUBLIC_URL` with the same HTTPS origin used in step 2. Portainer stores this separately from your shell.
5. Leave automatic updates disabled and select **Deploy the stack**.

For an existing stack, use **Edit stack settings** to check the URL, then **Pull and redeploy** to fetch the current Compose file. Preserve the volumes. The `airflow_init` container applies database migrations and should exit with code 0.

## 5. Set up the administrator

The stack uses Flask AppBuilder (FAB) authentication. Once PostgreSQL and Redis are healthy, run the CLI through the Compose entrypoint so it loads the same database credentials as the web UI. This temporary CLI container uses the existing stack network.

```bash
airflow_admin() {
    sudo env AIRFLOW_PUBLIC_URL="$AIRFLOW_PUBLIC_URL" \
        docker compose -p airflow --profile debug run --rm --no-deps \
        airflow-cli airflow users "$@"
}

airflow_admin list
```

If the expected administrator already exists, use that account. On a fresh installation, replace the placeholders below and enter a strong password at the interactive prompt. Store it in your password manager.

```bash
airflow_admin create \
    --username '[USER]' \
    --firstname '[FIRST-NAME]' \
    --lastname '[LAST-NAME]' \
    --role Admin \
    --email '[EMAIL]'
airflow_admin list
```

## 6. Configure the reverse proxy

Point the Airflow hostname at Caddy. The [Caddyfile](../../../nodes/reverse-proxy/services/caddy/Caddyfile) forwards the hostname to the API server on TCP 8094. Restrict that port to the reverse proxy in Proxmox, UFW and the Docker ingress filter. Follow the [Caddy deployment guide](../../../nodes/reverse-proxy/services/caddy/deployment.md) to validate and apply changes.

Compose maps `AIRFLOW_PUBLIC_URL` to `AIRFLOW__API__BASE_URL`. Keep the internal execution API URL on the Compose network. Check the public hostname and scheme if the login page redirects to localhost.

## 7. Verify the installation

```bash
sudo docker ps -a --filter label=com.docker.compose.project=airflow \
    --format '{{.Names}}  {{.Status}}'
curl -fsS "$AIRFLOW_PUBLIC_URL/api/v2/monitor/health"
curl -sS -o /dev/null -w '%{http_code}\n' "$AIRFLOW_PUBLIC_URL/api/v2/dags"
```

- Confirm that PostgreSQL, Redis, the API server, scheduler, DAG processor, triggerer and Celery worker are healthy. Check the component statuses in the health response.
- Expect HTTP 401 for the unauthenticated DAG request. Sign in through Caddy and check the DAG list, import errors and run history.
- If a restored login form reports a missing CSRF session token, reopen the login page in a private window.
- Keep workflows paused until their tools, storage and credentials are available. A successful import only confirms that Airflow can parse the DAG.

## Optional integrations

### Custom worker image

The standard deployment uses the pinned upstream image. The [custom Dockerfile](../../../nodes/docker-data/services/airflow/Dockerfile) includes tools such as FFmpeg, restic and yt-dlp. Review its base image and dependency versions before building. From the service directory, build a local candidate on the Docker host.

```bash
sudo docker build -t custom_airflow:3.0.4 .
```

Building the image leaves the running stack unchanged. Test it with the current entrypoint and read-only DAG mount before changing the image reference through GitOps. Prebuild the image on the target host because Portainer's Git checkout can be read-only during deployment.

### DockerOperator and Flower

The dbt DAG uses `DockerOperator`. Running it requires a reachable Docker engine, the job image, host-side bind paths and credentials. The standard stack omits the Docker socket and cloud credentials. Review access separately before enabling the DAG. Docker socket access grants control over the host.

The optional `flower` profile provides Celery monitoring. It requests a loopback binding on port 5555. Verify connectivity on the host before relying on it because Flower uses the internal Airflow network.
