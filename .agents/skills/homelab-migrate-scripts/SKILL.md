---
name: homelab-migrate-scripts
description: Migrate homelab scripts and service configuration into Git, reconstruct ordered commits from versioned drafts, reconcile live copies and document deployment and rollback.
---

# Homelab Script Migration

> [!NOTE]
> #Homelab #GitOps #Migration

## 1. Establish the source and destination

Read the [repository mandates](../../../AGENTS.md), [agent rules](../../AGENTS.md) and [style guide](../../../docs/style-guide.md). Identify the owning node or shared component, its deployment guide and existing callers. Record the current Git status and protect unrelated staged and working changes.

- Inventory drafts and group them by target file. Sort numeric suffixes naturally so `_v2` precedes `_v10`. Flag duplicate versions, gaps and uncertain ordering. Use only evidenced revisions.
- For a live migration, use [inventory.yml](../../../inventory.yml) and [SSH aliases](../../../shared/ssh/config) to locate the deployed files. Compare authorised read-only copies with the latest draft. Check symlink targets, service users, permissions, timers, cron entries and mounted paths.
- If live content differs, record the differences and establish which version should become canonical. Preserve a verified live revision as a distinct import where appropriate. Report missing access and unresolved drift before any cutover.

## 2. Prepare each revision

Use a stable lowercase kebab-case filename without version suffixes. Fit host-specific automation under `nodes/<host>/`, reusable operations under `shared/` and standalone application source under `projects/`. Check for a pre-existing target before replacing content.

Apply the current secrets policy to **every revision before staging**. Keep legitimate operational paths, internal addresses and IDs where the repository permits them. Use SOPS with age for tracked secrets and the service's runtime location for host-only material. Use placeholders in examples. Keep plaintext credentials, decrypted files and raw live exports out of Git, logs and commit messages.

- For symlinked shell scripts, resolve the real script path when loading adjacent resources. Verify the runtime environment path as the service user.
- For native services, follow the existing configuration mechanism. When rendering is needed, restrict substitution to intended variables, validate a private temporary file and install it atomically with appropriate ownership and permissions.
- For Portainer Git stacks, keep Compose in Git and verify absolute host mount sources and access for the container user. Preserve directory traversal permissions when restricting secret files.

## 3. Reconstruct history and verify

For a review-only request, present the ordered revision plan and proposed diff. For an authorised history import, work in an isolated branch or worktree when needed to protect existing changes.

1. Apply the earliest available sanitised revision to the canonical path. Stage only its intended files and inspect the staged diff, file modes and secrets handling. Commit with a subject identifying the component and imported revision.
2. Repeat in order at the same path. Preserve useful changelog details in commit bodies. Record identical revisions as skipped. Preserve original commit history where it already exists and use real import dates. On retry, inspect existing commits before resuming.
3. Compare the final tree with the agreed source. Explain intentional differences. Check shell syntax, applicable configuration validation, executable bits, symlinks and caller references. Use isolated tests for commands with side effects.

## 4. Document and hand over

Update the appropriate node or service `deployment.md` with prerequisites, secret provisioning, deployment commands, expected health checks and rollback. Summarise imported revisions, skipped drafts, validation results and pending decisions.

Keep original drafts available until the migration is verified and their removal authorised. Keep publication and live deployment within the operator's explicit scope. For an approved rollout, follow the repository's `ai-tools` GitOps workflow and target runbook. Verify the deployed revision and service health before retiring the previous entry point. Stop on failed checks and follow the documented rollback procedure.
