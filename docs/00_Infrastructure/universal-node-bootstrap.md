# Universal Node Bootstrap Guide

This guide outlines the standard boilerplate procedure required to bring any new or rebuilt node into the GitOps automation fold. This must be the very first step performed on a node before deploying any of its specific services.

## 1. Install Prerequisites

Ensure the machine has `git` installed:

```bash
# Debian/Ubuntu / Proxmox LXC
apt-get update && apt-get install -y git rsync

# Alpine
apk add git rsync
```

## 2. Clone the Repository

On Linux VMs and LXCs, use real checkouts under `/opt/dev`. Keep the directory root-owned. Physical hosts (`pve1`, `pve2` and `scratch-pc`) use `/opt/homelab-repo`.

```bash
install -d -m 0755 /opt/dev
git clone https://github.com/KnPk11/homelab.git /opt/dev/homelab_repo
```

## 3. GitOps Synchronisation Model (On-Demand Dispatch)

The homelab operates on a **deliberate, on-demand GitOps model** rather than background cron polling. Updates are authored and pushed to GitHub from **`ai-tools`**, then fanned out across the fleet on-demand via the `sync-nodes` utility.

### Fleet Dispatcher (`sync-nodes`)
From **`ai-tools`**, dispatch immediate repository pulls across target nodes over SSH:

```bash
# Check current git commit status across all nodes without pulling:
sync-nodes --status all

# Pull updates to specific nodes:
sync-nodes ops
sync-nodes docker-services k8s lab-vm

# Synchronise all online fleet nodes at once:
sync-nodes all

# Force reset nodes with dirty trees (if required):
sync-nodes --force ops
```

### Node Pull Script (`auto-pull-repo.sh` v2.0)
When executed (either via `sync-nodes` over SSH or manually on the host), `/opt/dev/homelab_repo/shared/scripts/auto-pull-repo.sh` enforces safety checks:
- **Non-Destructive Fast-Forward**: Performs a clean `git merge --ff-only` rather than an arbitrary hard reset.
- **Dirty Tree Protection**: Checks `git status --porcelain -uno`. If uncommitted changes to tracked files exist, it logs a warning and skips the pull to prevent data loss.
- **Change Detection**: Compares `HEAD` against `origin/main` and only touches files if remote commits exist.
- **Authoring Guard**: Hard-refuses to run on `ai-tools` to protect active development checkouts.

> [!NOTE]
> **No Crontab Entry Required**:
> Background cron jobs for `auto-pull-repo.sh` are decommissioned across all nodes. This prevents silent divergence, eliminates background API polling churn, and ensures code is only updated on appliances when deliberately deployed.

### Repository Scope & Deployment Rationale

`auto-pull-repo.sh` manages specific repositories based on their execution model:

| Repository | Auto-Pull Enabled? | Rationale |
| :--- | :--- | :--- |
| **`/opt/dev/homelab_repo`** | **Yes** (managed guests) | Fleet-wide infrastructure configs, maintenance playbooks and shared system utilities. The authoring node is excluded. Updates take effect on subsequent script executions without requiring process restarts. |
| **`/opt/dev/de-portfolio`** | **Yes** (`docker-data`, `docker-services` and `k8s`) | Apache Airflow DAGs (`/srv/airflow/dags -> /opt/dev/de-portfolio/airflow`) on `docker-data` and its rollback copy on `docker-services`. Spark reads `/opt/dev/de-portfolio/spark` on `docker-data` and `k8s`. |
| **`/opt/dev/web-apps` on `lab-vm` or `/opt/web-apps` on `scratch-pc`** | **No** (Deliberately excluded) | Web applications (`story-cards`, `homelab-dashboard`) run persistent in-memory processes (Python, Node). Background Git pulls do not restart running daemons and risk desynchronising dependencies (`venv`, `npm`) or database schemas. Web applications are updated via deliberate push/SSH deployments (`git pull` followed by process restart and verification). |
| **`/opt/dev/web-apps-private` on `lab-vm` or `/opt/web-apps-private` on `scratch-pc`** | **No** (Ad-hoc / Private) | Ad-hoc, experimental, or untracked private applications and background monitors on `scratch-pc` or `lab-vm` (e.g. `rtx-5090-scan-monitor`). Managed locally or synced from `ai-tools:/opt/dev/projects_private/`. Decoupled completely from public GitOps automation. |

> [!NOTE]
> **Application Directory Conventions**:
> - **`/opt/dev/web-apps` on `lab-vm` or `/opt/web-apps` on `scratch-pc`**: Public web applications repository (`github.com/KnPk11/web-apps`). Deployed explicitly.
> - **`/opt/dev/web-apps-private` on `lab-vm` or `/opt/web-apps-private` on `scratch-pc`**: Private, experimental, or host-specific applications and ad-hoc scripts. Authored under `ai-tools:/opt/dev/projects_private/` or maintained host-locally, kept completely outside public GitOps pipelines.

## 4. Proceed to Node-Specific Playbook

Once the node is bootstrapped and pulling changes autonomously, return to the node's specific `deployment.md` file to deploy its services.

## 5. Fleet-wide Homelab Watch

Rolled out from **`ai-tools`**. Do **not** copy these into each `nodes/*/deployment.md` — the host lists live with the scripts.

*   [SSH doorbell](../../shared/observability/ssh-doorbell/deployment.md) — PAM successful SSH on every Linux SSH host.
*   [Weekly sweep](../../shared/observability/weekly-sweep/deployment.md) — Sunday timer. Reboot flags on the Linux sweep hosts, CrowdSec on reverse-proxy, DSTNAT from ai-tools, planted-file presence where a local list exists.
*   [Monthly audit](../../nodes/ai-tools/services/monthly-audit/deployment.md) — reminder timer on **ops** (CT 112). Run `homelab-audit collect --light` or `--deep` on **ai-tools** and review with the audit skill. Homelab Watch delivery is optional.
*   [WAN saturation](../../nodes/ops/services/wan-saturation/deployment.md) — **ops** only. Minute poll of `pppoe-out1` via `mikrotik-backup`; Homelab Watch if RX/TX stay near the ISP circuit.

```bash
# on ai-tools, God Mode unlocked
/opt/dev/homelab_repo/shared/observability/ssh-doorbell/rollout.sh
/opt/dev/homelab_repo/shared/observability/weekly-sweep/rollout.sh

# on ops (CT 112)
/opt/dev/homelab_repo/nodes/ops/services/monthly-audit-reminder/deploy.sh
/opt/dev/homelab_repo/nodes/ops/services/wan-saturation/deploy.sh
```
