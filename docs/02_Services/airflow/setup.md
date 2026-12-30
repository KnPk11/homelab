# Airflow

Airflow runs on `docker-data` as a Git-backed Portainer stack. The [deployment guide](../../../nodes/docker-data/deployment.md) covers the persistent volumes, credentials and runtime settings. The [Compose definition](../../../nodes/docker-data/services/airflow/docker-compose.yml) pins the images.

## Access and storage

Caddy publishes the web UI over HTTPS. Set `AIRFLOW_PUBLIC_URL` to the external HTTPS origin in Portainer. Only the reverse proxy can reach the API server on TCP 8094.

PostgreSQL 16 holds users, DAG metadata and run history. Task logs use a separate volume. Redis brokers Celery tasks. Preserve the database, logs and runtime credentials when redeploying.

## DAGs

The stack mounts the portfolio DAG directory read-only. Review changes before syncing because DAG parsing executes Python even when schedules are paused. Check the DAG processor, scheduler, triggerer, API server and worker after deployment. The init container should exit successfully.

Keep workflows paused until their external tools, credentials and storage are available. The stack has no Docker socket or cloud credentials.
