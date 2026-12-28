# Homelab Audit

> [!NOTE]
> #Security #Audit #Maintenance

## 1. Install on ai-tools

Use the [security playbook](../../../../docs/03_Maintenance/security-audit-playbook.md). From the repository root run `nodes/ai-tools/services/monthly-audit/deploy.sh` as root with Python 3.10+ and Bash installed. Verify `homelab-audit status`. The previous monthly-audit command and its history remain available for migration. Existing SSH and Telegram settings come from /etc/default/monthly-audit when present.

Roll out the [weekly sweep](../../../../shared/observability/weekly-sweep/deployment.md) first, then deploy the [ops reminder](../../../ops/services/monthly-audit-reminder/deployment.md). Check the first saved sweep before relying on its coverage.

## 2. Collect

### Choose an interactive agent

Start in `/opt/dev/homelab_repo` on `ai-tools` with authorised access to the private audit directory. Launch one installed harness with `codex`, `agy`, `grok` or `opencode`. The current session selects the agent. If the harness does not discover the skill, ask it to read `.agents/skills/homelab-audit/SKILL.md` explicitly. The CLI handles collection and reporting. Headless agent selection is a proposed extension.

**Agent-led collection.** After checking weekly alerts, run `ai-key-unlock && source ~/.ssh/ai-key-agent.sh` before launching the harness. A sample request follows.

> Use homelab-audit to collect a fresh light snapshot with --lock. Review the saved evidence, compare with the previous report, save the findings and preview the Telegram digest. Leave delivery to me.

**Review an existing snapshot.** Run `homelab-audit history` and choose the snapshot ID. Launch the harness from the repository root without unlocking SSH. Substitute the selected ID below.

> Use homelab-audit to review snapshot [ID] using only saved evidence. Flag gaps and regressions. Show me your proposed findings before saving a report.

For a second opinion on a reviewed snapshot, request a read-only assessment in chat. The CLI accepts one published report per snapshot.

### Manual collection

Review weekly alerts first. Resolve RED controls before routine review. Collect monthly light and quarterly deep (January, April, July and October). Deep adds Lynis and Docker Bench. Collection uses the existing router backup identity and refreshes the private router checkout. Only commit metadata and change counts enter the snapshot.

```bash
ai-key-unlock && source ~/.ssh/ai-key-agent.sh
homelab-audit collect --light --lock
homelab-audit history
homelab-audit status
```

Substitute `--deep` for quarterly work. Omit `--lock` to retain the usual key TTL. Review needs no SSH. Root-only /var/lib/homelab-audit holds snapshots, latest and reports. Inspect manifest.json and summary.json before reading individual evidence files. Weekly results older than eight days are unknown. Verify guest coverage and backup success independently of PBS directory timestamps.

## 3. Review

Use the [audit skill](../../../../.agents/skills/homelab-audit/SKILL.md). Store a private JSON array as findings.json under the selected snapshot with mode 600. Use stable host/check identifiers. For example,

```json
[{"id":"lab-vm/reboot","bucket":"track","fact":"Reboot flag present. Plan a maintenance window."}]
```

Allowed buckets are fix_now, track, needs_baseline_update and accepted. Use resolved with positive evidence for an open finding. Omitted unresolved findings carry forward as unverified. For accepted findings the operator maintains /var/lib/homelab-audit/exceptions.json with an entry such as `{"lab-vm/reboot":{"reason":"Approved window pending","review":"2030-01-01"}}`. Review dates are optional. Reassess due exceptions. Never infer approval from a previous digest alone.

```bash
cd /var/lib/homelab-audit
id=$(basename "$(readlink -f latest)")
homelab-audit report --snapshot "$id" --input "snapshots/$id/findings.json"
homelab-audit compare --snapshot "$id"
homelab-audit report --snapshot "$id"
homelab-audit notify --snapshot "$id" --dry-run
```

Pin the ID at the start of review. Publish reports in chronological order. Each reviewed snapshot has an immutable digest.json and report.md under reports. Preview before using `homelab-audit notify --snapshot "$id"` for authorised delivery. The Telegram digest contains only counts and the snapshot ID. A hosted agent may also receive the evidence it reads during review.

## 4. Retention

Preview with `homelab-audit retention --keep 12`. Choose the count for the local policy and add `--apply` only after review. This removes eligible reviewed snapshots outside the newest count. Pending evidence and compact reports are retained for comparisons. No automatic deletion runs.
