---
name: homelab-cleanup
description: Audit disk pressure, stale upgrade artefacts and retention in this homelab using its fleet cleanup playbook. Produce a read-only candidate report for Linux, Proxmox, PBS and Docker.
---

# Homelab Cleanup

> [!NOTE]
> #Maintenance #Cleanup #Storage

## 1. Establish scope and baseline

- Use the [cleanup playbook](../../../docs/03_Maintenance/cleanup-playbook.md) as the procedure. Resolve hosts and guest IDs in [inventory.yml](../../../inventory.yml) and access in [shared/ssh/config](../../../shared/ssh/config). For privileged SSH, use the [AI SSH key runbook](../../../nodes/ai-tools/services/ai-ssh-key/deployment.md) and report hosts you cannot inspect.
- Treat the [weekly sweep](../../../shared/observability/weekly-sweep/deployment.md) as a lead. Confirm the affected host, filesystem, mount or pool, current utilisation and any requested free-space target. Capture timestamped read-only measurements and distinguish filesystem usage, thin-pool allocation and PBS datastore usage.

## 2. Audit candidates and protections

- Follow section 2 of the cleanup playbook for scan roots, host-specific hotspots and exclusions. Preserve the documented DR dumps, utility ISOs, active log mounts, Tailscale and Pulse state, and package-managed files. Resolve symlinks, open files, running versions and service ownership. Check references from stopped workloads, mounts, templates, clone parents and recovery plans before marking anything as a candidate.
- Check journal limits, APT cache, [VS Code server pruning](../../../docs/03_Maintenance/vscode-server-prune.md), Docker pruning and TRIM using the relevant runbook sections. Account for the NAS exclusion from VS Code pruning and the difference between host or VM TRIM and LXC TRIM. The Docker timer covers unused images and build cache. Treat stopped containers and named volumes as protected pending ownership and dependency checks.
- Review Proxmox snapshot age, dependencies and `keep-` pins against section 3 of the cleanup playbook. For PBS, use the [PBS deployment runbook](../../../nodes/pbs/deployment.md) and [backup playbook](../../../docs/03_Maintenance/backup-playbook.md) to check retention, verification and offline copies. PBS pruning removes snapshot references and garbage collection reclaims eligible chunks. Keep datastore chunks outside manual cleanup.

## 3. Report the dry run

Rank findings by host and filesystem or pool. Include the exact path or object, owner, evidence, keep/review/candidate status, estimated reclaimable bytes and next check. Use unique allocated bytes where measurable and report unknown savings separately, especially for shared layers, snapshots and deduplicated backups. State whether verified candidates meet the target. For a separately authorised apply, describe the baseline comparison and checks for service health and retained restore points. Keep this workflow read-only, including when a runbook shows apply commands.
