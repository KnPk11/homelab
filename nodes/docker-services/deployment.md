# docker-services: Master Bootstrap Guide

> **Hostname:** `docker-services` | **IP:** `192.168.50.95` | **Proxmox:** VM 100 | **Type:** Proxmox VM (Docker & Portainer)

This node (`docker-services`, `192.168.50.95`, Proxmox VM 100) serves as the primary Docker container and Portainer application host for the homelab.
Data engineering is dormant. Keep the Airflow, dbt and Kafka definitions and original state for rollback. Use [docker-data](../docker-data/deployment.md) for future recovery. Do not deploy these stacks here.


---

## 1. System Bootstrap & GitOps Model

1. **Proxmox VM Provisioning:** Review resource allocation in **[Proxmox VM Spec](../../docs/00_Infrastructure/proxmox/guests/docker-services.md)** (VM 100, 8 cores, 8 GB RAM).
2. **Universal Bootstrap:** Follow the **[Universal Node Bootstrap Guide](../../docs/00_Infrastructure/universal-node-bootstrap.md)** to install base prerequisites and link GitOps.
3. **GitOps Clone (`/opt/homelab-repo`):** Holds tracked compose files, templates, and deployment scripts only. It is strictly disposable and updated on-demand via `sync-nodes`.
4. **Runtime Secrets (`/srv/<service>/`):** Live as real files on the host only. Never commit decrypted secret files or create reverse-symlinks pointing back into the clone.
5. **Host Scripts (`/opt/scripts/...`):** Host-level operational scripts (e.g. UFW) with dedicated runtime configuration.
6. **Compose `${VAR}` Interpolation:** Set environment variables in Portainer stack definitions or keep a host-local `.env` **only under `/srv/<service>/`** when running compose with that project directory.

### Secret Naming Conventions

| Kind | Pattern | Examples |
| :--- | :--- | :--- |
| Compose project env (domains, multi-key config) | **`/srv/<service>/.env`** | `grafana`, `n8n`, `webdav`, `nextcloud`, `airflow`, … |
| Prefixed multi-key env (deploy scripts, not Compose auto-load) | **`/srv/<service>/<service>.env`** | `dashy/dashy.env`, `dozzle/dozzle.env` |
| Single password / token / key file | **`/srv/<service>/<name>.secret`** | `*_password.secret`, `*_token.secret`, raw tokens |
| App-specific password files | Upstream naming when required | `glances.pwd` |

> [!NOTE]
> Docker Compose only auto-loads a file named **`.env`** for `${VAR}` interpolation in compose files — do not rename those to `service.env` unless Portainer explicitly supplies the environment variables.

### Recovery / Restore Checklist

1. Pull the GitOps repository to `/opt/homelab-repo`.
2. Restore secret files under `/srv/<service>/` from the secrets vault (or recreate from `*.example` files).
3. Run service deployment scripts where required (`dashy`, `privatebin`, `mediamtx`, `dbt`, `nextcloud`, `dozzle`, `glances`, `grafana`, `gitea`).
4. Re-apply host firewall rules ([`scripts/ufw.sh`](scripts/ufw.sh)).
5. Deploy or update Portainer stacks from compose files in `nodes/docker-services/services/`.

---

## 2. Host Security & Firewall (UFW)

Host-local firewall rules are managed via the tracked script [`scripts/ufw.sh`](scripts/ufw.sh).

### 2.1 Firewall Installation & Deployment

1. Symlink the tracked firewall script into `/usr/local/bin/firewall`:
   ```bash
   sudo chmod +x /opt/homelab-repo/nodes/docker-services/scripts/ufw.sh
   sudo ln -sfn /opt/homelab-repo/nodes/docker-services/scripts/ufw.sh /usr/local/bin/firewall
   ```

2. Apply the firewall configuration:
   ```bash
   sudo firewall
   ```

### 2.2 UFW rules (host input)

`scripts/ufw.sh` is non-resetting (matching `docker-critical`) and installs/reloads `scripts/docker-ingress.nft` alongside UFW. Retire obsolete UFW rules explicitly.

- **Full Trust Zones:**
  - Main LAN (`192.168.88.0/24`)
  - Caddy Reverse Proxy (`192.168.50.101`)
  - AI Tools (`192.168.50.105`) & AI Tools DR (`192.168.50.115`)
  - Docker Internal Subnet (`172.16.0.0/12`)
- **Restricted VPN Zones (`10.5.0.0/24`, plus Tailscale `vpns` SNAT `192.168.50.87`):**
  - SSH (`22/tcp`)
  - Gitea SSH (`2222/tcp`)
- **UFW service allowances (aligned with `100.fw` and `docker-ingress.nft`):**
  - qBittorrent Web UI (`8091/tcp`): `192.168.88.0/24`, `10.5.0.0/24`, `192.168.50.0/24`
  - MediaMTX: `1935/tcp` (RTMP), `8554/tcp` (RTSP), `8888/tcp` (HLS)
  - Nextcloud Talk: `3478/tcp+udp` (STUN/TURN) — HPB (`8105/tcp`) is proxied via Caddy (`192.168.50.101`) only

### 2.3 Docker forwarding

`scripts/docker-ingress.nft` filters new traffic from ens18 to docker0 and br-* after CrowdSec and before Docker. Only DNAT to published ports on the VM address qualifies. An accept here still passes through Docker’s filter. Host SSH, userland proxies, container egress and bridge-to-bridge traffic are outside this policy.

Allow the current Caddy backends (including HPB 8105) from the proxy, Gitea SSH and qBittorrent UI from their respective Proxmox source lists, and direct MediaMTX TCP 1935/8554/8888 and Talk TCP/UDP 3478. Review both layers when changing ports, clients, NICs or bridge names. WebRTC 8889 and torrent 8999 have no direct exception.

For first installation only, run as root after GitOps sync. Check for an existing table before scheduling deletion. For updates use the previous installed policy as the rollback command instead.

```bash
cd /opt/homelab-repo/nodes/docker-services/scripts
nft -c -f docker-ingress.nft
systemd-run --unit=rollback-ingress --on-active=5min /usr/sbin/nft delete table inet docker_services
nft -f docker-ingress.nft
nft list table inet docker_services
```

Check fresh SSH, proxy backends, allowed Gitea SSH and denied proxy access to TCP 2222. After successful checks and while the timer is still pending, persist the policy alongside the existing network wait override.

```bash
install -Dm644 docker-ingress.nft /etc/docker/ingress.nft
install -Dm644 ingress.conf /etc/systemd/system/docker.service.d/10-ingress.conf
systemctl daemon-reload
systemctl show docker -p ExecStartPre
systemctl stop rollback-ingress.timer
```

Docker reloads the table before each daemon start. After any full ruleset flush, reapply the file with `nft -f /etc/docker/ingress.nft` and check counters.

---

## 3. Host Utilities & Maintenance

- **Docker Service Lifecycle (`scripts/docker-ctl.sh`):**
  Stops or starts Docker socket, daemon, and containerd cleanly for host maintenance without triggering systemd auto-restarts:
  ```bash
  sudo /opt/homelab-repo/nodes/docker-services/scripts/docker-ctl.sh stop
  sudo /opt/homelab-repo/nodes/docker-services/scripts/docker-ctl.sh start
  ```
- **Network Wait Helper (`scripts/wait-for-network.sh`):**
  Blocks execution until `ens18` receives static IP `192.168.50.95`. Installed via the tracked systemd drop-in [`scripts/docker-service-override.conf`](scripts/docker-service-override.conf) at `/etc/systemd/system/docker.service.d/override.conf`.
- **Weekly Docker Prune (`scripts/docker-prune.sh` + `docker-prune.timer`):**
  Prunes unused Docker images and build cache older than 7 days (`until=168h`) every Sunday at `03:30` (before the `04:20` PBS backup) and runs `fstrim` on `/mnt/appdata`. Never touches Docker volumes or stopped containers.
  ```bash
  sudo chmod +x /opt/homelab-repo/nodes/docker-services/scripts/docker-prune.sh
  sudo ln -sfn /opt/homelab-repo/nodes/docker-services/scripts/docker-prune.sh /usr/local/sbin/docker-prune.sh
  sudo ln -sfn /opt/homelab-repo/nodes/docker-services/scripts/docker-prune.service /etc/systemd/system/docker-prune.service
  sudo ln -sfn /opt/homelab-repo/nodes/docker-services/scripts/docker-prune.timer /etc/systemd/system/docker-prune.timer
  sudo systemctl daemon-reload && sudo systemctl enable --now docker-prune.timer
  ```
- **Web-Compromise Watchdog:**
  Monitors Docker daemon socket events and `/proc` cgroups for unauthorised reverse shells or privileged container creation. See **[Web Compromise Watch Guide](../../shared/observability/web-compromise-watch/deployment.md)**.

---

## 4. Backup Infrastructure

| Backup Target | Type | Runbook / Script | Destination |
| :--- | :--- | :--- | :--- |
| **Kopia Backups (Archived)** | Client filesystem snapshot (retired) | [archive/scripts/kopia](../../archive/scripts/kopia/deployment.md) | OMV NFS (`/mnt/nas/Apps/Kopia/homelab-backup`) |
| **Gitea Repositories** | Atomic dump (`gitea dump`) | [services/gitea/deployment.md](services/gitea/deployment.md) | OMV NFS (`/mnt/nas/Apps/gitea_backups`) |
| **GitHub Mirroring** | Gickup sync + rotating timestamped .zip (keep last 7) | [services/github-backup/deployment.md](services/github-backup/deployment.md) | OMV NFS (`/mnt/nas/Apps/github_backups`) |

---

## 5. Master Container Inventory

All services hosted on `docker-services` are catalogued below:

| Service | Primary Port(s) / Network | Compose / Service Path | Secrets / Host Config | Runbook / Setup Guide |
| :--- | :--- | :--- | :--- | :--- |
| **Airflow** | `8094:8080` (UI), `caddy_public` | `services/airflow/docker-compose.yml` | `/srv/airflow/.secrets/`, `/srv/airflow/.env` | [Section 6.1](#61-airflow-service) |
| **Dashy** | `9102:8080`, `caddy_public`, `caddy_private` | `services/dashy/docker-compose.yml` | `/srv/dashy/dashy.env` → `config.yml` | [Section 6.3](#63-other-services-with-deploy-scripts) |
| **DBT** | CLI / Container | `services/dbt/docker-compose.yml` | `/srv/dbt/.env`, `/srv/dbt/.secrets/` | [Section 6.2](#62-dbt-service) |
| **Dozzle** | `9105:8080`, `caddy_public` | `services/dozzle/docker-compose.yml` | `/srv/dozzle/dozzle.env` → `users.yml` | [services/dozzle/deployment.md](services/dozzle/deployment.md) |
| **FileBrowser Quantum** | `9101:8080` | `services/filebrowser-quantum/docker-compose.yml` | `/srv/filebrowser-quantum/filebrowser_password.secret` | [docs/02_Services/filebrowser-quantum](../../docs/02_Services/filebrowser-quantum/setup.md) |
| **Gitea** | `3000:3000`, `2222:2222` (LAN SSH), `caddy_private` | `services/gitea/docker-compose.yml` | `/srv/gitea/.env` | [services/gitea/deployment.md](services/gitea/deployment.md) |
| **GitHub Backup** | Host systemd timer (`03:00 UTC`) | `services/github-backup/github-backup.service` | `/srv/github-backup/.env` | [services/github-backup/deployment.md](services/github-backup/deployment.md) |
| **Glances** | `61208:61208`, `caddy_private` | `services/glances/docker-compose.yml` | `/srv/glances/glances.pwd`, `glances_influx_token.secret` | [docs/02_Services/glances](../../docs/02_Services/glances/setup.md) |
| **Grafana** | `3005:3000`, `3100:3100` (Loki), `caddy_private` | `services/grafana/docker-compose.yml` | `/srv/grafana/.env`, `grafana_password.secret` | [docs/02_Services/grafana](../../docs/02_Services/grafana/setup.md) |
| **Immich** | Internal, `caddy_public` | `services/immich/docker-compose.yml` | `/srv/immich/immich_database_password.secret` | [docs/02_Services/immich](../../docs/02_Services/immich/setup.md) |
| **InfluxDB** | `8086:8086`, `caddy_private` | `services/influxdb/docker-compose.yml` | `/srv/influxdb/influxdb_password.secret` | [docs/02_Services/influxdb](../../docs/02_Services/influxdb/setup.md) |
| **Jellyfin** | `8096:8096`, `caddy_public` | `services/jellyfin/docker-compose.yml` | `/srv/jellyfin/config` | [docs/02_Services/jellyfin](../../docs/02_Services/jellyfin/setup.md) |
| **Kafka** | `9092:9092` | `services/kafka/docker-compose.yml` | Compose configuration | [docs/02_Services/kafka](../../docs/02_Services/kafka/setup.md) |
| **Lychee** | `8183:8000` | `services/lychee/docker-compose.yml` | `/srv/lychee/.env` | [docs/02_Services/lychee](../../docs/02_Services/lychee/setup.md) |
| **MediaMTX** | `8554` (RTSP), `1935` (RTMP), `8888` (HLS) | `services/mediamtx/docker-compose.yml` | `/srv/mediamtx/.env` → `mediamtx.yml` | [Section 6.3](#63-other-services-with-deploy-scripts) |
| **MeTube** | `8181:8081`, `caddy_private` | `services/metube/docker-compose.yml` | Compose configuration | [docs/02_Services/metube](../../docs/02_Services/metube/setup.md) |
| **n8n** | Internal, `caddy_private` | `services/n8n/docker-compose.yml` | `/srv/n8n/n8n_password.secret`, `n8n_secret_key.secret` | [docs/02_Services/n8n](../../docs/02_Services/n8n/setup.md) |
| **Nextcloud** | `8104:80`, `8105:8081` (HPB), `3478` (TURN) | `services/nextcloud/docker-compose.yml` | `/srv/nextcloud/.env`, `nextcloud_mysql_password.secret` | [Section 6.3](#63-other-services-with-deploy-scripts) |
| **Open-WebUI** | `3002:8080` | `services/open-webui/docker-compose.yml` | `/srv/open-webui/.env` | [docs/02_Services/open-webui](../../docs/02_Services/open-webui/setup.md) |
| **PhotoPrism** | `2342:2342`, `caddy_public` | `services/photoprism/docker-compose.yml` | `/srv/photoprism/.env`, `photoprism_password.secret` | [docs/02_Services/photoprism](../../docs/02_Services/photoprism/setup.md) |
| **Pinchflat** | Internal, `caddy_shared` (WireGuard) | `services/pinchflat/docker-compose.yml` | `/srv/pinchflat/config`, WireGuard config | [docs/02_Services/pinchflat](../../docs/02_Services/pinchflat/setup.md) |
| **Portainer** | `127.0.0.1:9443` & `192.168.50.95:9443` | `services/portainer/docker-compose.yml` | `/srv/portainer/data` | [docs/02_Services/portainer](../../docs/02_Services/portainer/setup.md) |
| **PrivateBin** | `8180:8080`, `caddy_public` | `services/privatebin/docker-compose.yml` | `/srv/privatebin/.env` → `conf.php` | [Section 6.3](#63-other-services-with-deploy-scripts) |
| **qBittorrent VPN** | `8091:8091` (UI), `8999` (Torrent TCP/UDP) | `services/qbittorrentvpn/docker-compose.yml` | `/srv/qbittorrentvpn/wireguard`, `vpn_credentials.secret` | [docs/02_Services/qbittorrentvpn](../../docs/02_Services/qbittorrentvpn/setup.md) |
| **Syncthing** | `192.168.50.95:8384` (UI), `22000`, `21027/udp` | `services/syncthing/docker-compose.yml` | `/srv/syncthing/config` | [docs/02_Services/syncthing](../../docs/02_Services/syncthing/setup.md) |
| **Tube-Sync** | `127.0.0.1:4848` | `services/tube-sync/docker-compose.yml` | `/srv/tubesync/config` | [docs/02_Services/tube-sync](../../docs/02_Services/tube-sync/setup.md) |
| **Uptime Kuma** | `3003:3001` | `services/uptime-kuma/docker-compose.yml` | `/srv/uptime-kuma/data` | [docs/02_Services/uptime-kuma](../../docs/02_Services/uptime-kuma/setup.md) |
| **Web-Compromise Watch** | Internal observability daemon | `services/web-compromise-watch/telegram.env` | `/srv/web-compromise-watch/telegram.env` | [services/web-compromise-watch](services/web-compromise-watch/deployment.md) |
| **WebDAV** | `8084:80` | `services/webdav/docker-compose.yml` | `/srv/webdav/config.yaml`, `webdav_password.secret` | [docs/02_Services/webdav](../../docs/02_Services/webdav/setup.md) |
| **What's Up Docker** | `3001:3001` | `services/whats-up-docker/docker-compose.yml` | `/srv/whats-up-docker/.env` | [docs/02_Services/whats-up-docker](../../docs/02_Services/whats-up-docker/setup.md) |
| **yt-dlp WebUI** | `127.0.0.1:3033` | `services/yt-dlp-webui/docker-compose.yml` | `/srv/yt-dlp-webui/config` | [docs/02_Services/yt-dlp-webui](../../docs/02_Services/yt-dlp-webui/setup.md) |

---

## 6. Service-Specific Deployment Runbooks

Before reactivating a dormant service, check its data format and release notes, then pin a compatible build. The cached Grafana OSS image matched 12.4.0. Verify support before exposing it. No exact prior build was confirmed for dbt, Glances (both variants), Kafka, n8n, TubeSync, yt-dlp WebUI or the Airflow database and cache. Preserve existing data and plan a PostgreSQL 13 migration before restarting Airflow.

For Gitea, update the release tag and digest together. Review the running image references in the monthly audit's `docker-images.txt`. Its REVIEW lines flag common floating tags and partial versions for inspection. UPSTREAM identifies the Anytype Netcheck exception. The check does not query registries or determine support status.

### 6.1 Airflow Service

> Architectural Reference: [docs/02_Services/airflow](../../docs/02_Services/airflow/setup.md)

1. Restore secret files under `/srv/airflow/.secrets/` (`airflow_fernet_key.secret`, `airflow_jwt_secret.secret`) and `/srv/airflow/.env` (from `airflow.env`).
2. Build the custom image locally on the Docker host:
   ```bash
   docker build -t custom_airflow:3.0.4 /opt/homelab-repo/nodes/docker-services/services/airflow
   ```
3. Deploy the stack in Portainer using the compose file in the repository (`docker-compose.yml` references `custom_airflow:3.0.4` directly without `build:` so Portainer's read-only runner does not attempt in-container builds).

### 6.2 DBT Service

> Architectural Reference: [docs/02_Services/dbt](../../docs/02_Services/dbt/setup.md)

1. Place secrets on the host:
   ```bash
   sudo mkdir -p /srv/dbt/.secrets
   sudo cp /opt/homelab-repo/nodes/docker-services/services/dbt/.env.example /srv/dbt/.env
   # Populate postgres_password.secret and gcp-creds.json under /srv/dbt/.secrets/
   ```
2. Render profiles configuration:
   ```bash
   sudo /opt/homelab-repo/nodes/docker-services/services/dbt/deploy-app.sh
   ```
3. Deploy the stack in Portainer using the compose file in the repository.

### 6.3 Other Services with Deploy Scripts

The following services utilise a local `deploy-app.sh` script to render configuration templates into `/srv/<service>/` before starting containers:

| Service | Deploy Script | Secret / Environment Location |
| :--- | :--- | :--- |
| **Dashy** | `services/dashy/deploy-app.sh` | `/srv/dashy/dashy.env` |
| **Dozzle** | `services/dozzle/deploy-app.sh` | `/srv/dozzle/dozzle.env` |
| **Glances** | `services/glances/deploy-app.sh` | `/srv/glances/glances.pwd`, `glances_influx_token.secret` |
| **Grafana** | `services/grafana/deploy-app.sh` | `/srv/grafana/.env`, `grafana_password.secret` |
| **MediaMTX** | `services/mediamtx/deploy-app.sh` | `/srv/mediamtx/.env` |
| **Nextcloud** | `services/nextcloud/deploy-app.sh` | `/srv/nextcloud/.env`, `nextcloud_mysql_password.secret` |
| **PrivateBin** | `services/privatebin/deploy-app.sh` | `/srv/privatebin/.env` |

Execute any required deploy script from the repository:
```bash
cd /opt/homelab-repo/nodes/docker-services/services/<service>
sudo ./deploy-app.sh
```

---

## 7. Health Verification

Execute the following commands on `docker-services` to verify node health:

```bash
# 1. Verify firewall rules
sudo ufw status verbose

# 2. Check running Docker containers
docker ps --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}"

# 3. Verify internal connectivity to Portainer
curl -kI https://127.0.0.1:9443
```

## Five-minute disk alerts

Run `sudo /opt/homelab-repo/shared/observability/disk-watch/deploy.sh` to install the [shared disk watcher](../../shared/observability/disk-watch/deployment.md) for both `/` and `/mnt/appdata`.

## Docker log limits

Run `sudo /opt/homelab-repo/shared/scripts/configure-docker-logging.sh` to stage the local driver with three 20 MB files per container. It validates the merged configuration and leaves running containers alone. Restart Docker in a maintenance window and check `docker info --format '{{.LoggingDriver}}'`. Recreate containers using their existing deployment definitions to inherit the default. Preserve stricter explicit Compose limits and capture any required old logs first.

## System journal

The persistent journal is capped at 500 MB with a maximum retention of one month. After GitOps synchronisation, apply the [journald drop-in](scripts/99-homelab-size.conf) independently of Docker.

```bash
sudo install -m 0644 /opt/homelab-repo/nodes/docker-services/scripts/99-homelab-size.conf /etc/systemd/journald.conf.d/99-homelab-size.conf
sudo systemctl restart systemd-journald
systemd-analyze cat-config systemd/journald.conf | grep -E '^(SystemMaxUse|MaxRetentionSec)='
```

## Retired Vaultwarden instance

[VM 113](../docker-critical/deployment.md#vaultwarden) owns the live vault. Leave the old container stopped with restart policy `no`. Its data and encrypted source credentials are retained for recovery. Do not start it against stale data.

## Retired Anytype stack

VM 113 now runs [Anytype](../docker-critical/services/anytype/README.md). Keep the old project stopped. Retain the source data for rollback until client sync and file access have been validated. Never run both copies of the same network.
