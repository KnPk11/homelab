---
name: hc-review
description: Perform a read-only, adversarial review of diffs, configs, scripts, or docs against homelab repo standards—or delegate that cold review to another Herdr Core (hc) terminal. Use when asked to review changes, get a second opinion from another agent, or check work before committing.
---

# Herdr Core Review

> [!NOTE]
> #Herdr #HerdrCore #Review #Quality

## 1. Choose mode

- **Direct review (this terminal is the reviewer):** Stay strictly read-only. Do not edit files, stage, commit, push, or run destructive commands.
- **Delegated cold review (sending to another terminal):** Use the [hc-delegate](../hc-delegate/SKILL.md) workflow to ask an idle peer terminal (e.g. Codex reviewing Antigravity's work, or vice versa) to run this review against the current diff. Give it the exact scope and tell it to stay read-only.

## 2. Inspect scope

1. Confirm what is being reviewed (`git status -s`, `git diff`, `git diff --cached`, a specific commit, or named files).
2. Read enough surrounding context in touched files to spot broken assumptions, hidden callers, or edge cases—do not rely only on hunk lines.
3. Never expose or print plaintext secrets if encountered; report the path and risk instead.

## 3. Check against homelab standards

- **Correctness & regressions:** Logic bugs, race conditions, wrong paths/IDs, unhandled errors, or commands that fail under the real runtime environment.
- **Security & secrets:** Plaintext credentials or tokens, improper file permissions, unnecessary root/socket exposure, SOPS compliance per [AGENTS.md](../../../AGENTS.md) and [.agents/AGENTS.md](../../AGENTS.md).
- **Docs & style:** British English, sanitisation in `docs/` (no personal branding, real public domains/IPs, or host secret paths), compact markdown formatting per [docs/style-guide.md](../../../docs/style-guide.md).
- **Repo conventions:** Pinned Docker image tags, Proxmox snapshot preference before upgrades, lowercase `kebab-case` directory/file names, no duplicate `_v1`/`_v2` copies.

## 4. Report findings

Return a concise, prioritised review:

- **Findings** (highest severity first: `High`, `Medium`, `Low`), each with:
  - File path and line reference
  - What is wrong and why it matters
  - Concrete, minimal suggested fix
- **No blocking issues:** State that explicitly if nothing serious is found.
- **Residual risks / gaps:** Mention anything you could not verify (e.g. unrun tests, live host checks, or sandbox limits).

Do not pad the report with praise or nitpicks unrelated to the requested change. When relaying a peer terminal's review back to the user, call out whether you agree with each finding and note any disagreements.
