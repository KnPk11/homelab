---
name: homelab-maintenance
description: Assess readiness for planned upgrades, restarts or outages in this homelab using its inventory, deployment runbooks, PBS coverage and recovery procedures. Produce a read-only go or hold recommendation.
---

# Homelab Maintenance

> [!NOTE]
> #Maintenance #Preflight #Proxmox

## 1. Identify the change

- From the homelab checkout on `ai-tools`, resolve the target, role and guest ID in [inventory.yml](../../../inventory.yml). Use [shared/ssh/config](../../../shared/ssh/config) for access and `nodes/<host>/deployment.md` and the relevant service deployment runbook for expected state. For privileged SSH, follow the [AI SSH key runbook](../../../nodes/ai-tools/services/ai-ssh-key/deployment.md). Record unavailable checks if access is locked.
- Identify the change, version, window, dependent workloads and affected shared services. Confirm a management and recovery route that survives the proposed outage, especially when DNS, ingress, storage, PBS or `ai-tools` is in scope. Check current health, capacity and conflicting jobs through authorised read-only inspection.

## 2. Verify recovery coverage

- Use the [backup playbook](../../../docs/03_Maintenance/backup-playbook.md) and [PBS deployment runbook](../../../nodes/pbs/deployment.md) to check recent successful backups, verification and available restore evidence. Confirm coverage for the actual guest disks, mount points, runtime configuration and secrets. Check excluded mounts and separate copies where relevant. Report backup completion, verification and tested restore separately.
- Use section 3 of the [cleanup playbook](../../../docs/03_Maintenance/cleanup-playbook.md) for rollback planning. For routine guest upgrades, plan a brief quiesce and a Proxmox snapshot where supported. Check snapshot support and headroom, account for the 14-day pruning rule and retain the independent PBS recovery path. Consider a logical database dump for major engine upgrades or risky schema migrations.
- For planned repository-managed changes, describe the GitOps path in [AGENTS.md](../../../AGENTS.md) and the target deployment runbook. Keep the preflight read-only. For disk-pressure triage, use the [cleanup skill](../homelab-cleanup/SKILL.md).

## 3. Report readiness

Lead with go or hold. Record each prerequisite as pass, blocked or unknown, with timestamps and the source of live observations. Hold when a critical prerequisite lacks evidence. Give the shortest check that can resolve each blocker, followed by the proposed sequence, stop and rollback triggers, and post-change service and dependency checks. Flag runbook drift and redact sensitive evidence. Keep proposed actions separate from observed results.
