---
name: hc-delegate
description: Delegate tasks, request reviews, or coordinate parallel work across other live Herdr Core (hc) agent terminals (such as Antigravity and Codex) on ai-tools. Use when asked to hand work to another terminal, run a worker/orchestrator split, fan out tasks, or hand over context between AI harnesses.
---

# Herdr Core Delegation

> [!NOTE]
> #Herdr #HerdrCore #Orchestration #MultiAgent

## 1. Discover terminals and safety checks

- Run `hc ls --table` to identify live terminals, their IDs (e.g. `t17`, `t18`), agent type, working directory, and status (`running`, `working`, `idle`).
- Check `$HC_TERMINAL_ID` so you never send a task to yourself.
- Confirm whether the target is `idle` before sending. Do not interrupt a `working` terminal with `--force` unless explicitly asked.
- On `ai-tools`, both Codex (`homelab` profile) and Antigravity (`~/.gemini/antigravity-cli/settings.json` with `write_file(/run/user/0/herdr-core)` and `command(hc)`) are configured to access `/run/user/0/herdr-core` inside their sandboxes (restart a session if it was launched before the setting was added).
- Never allow two agents to edit the same Git checkout concurrently. If parallel writers are needed, create separate Git worktrees (`git worktree add`). When spawning extra Codex workers, pass `codex --no-daemon` so concurrent sessions do not collide on `HC_TERMINAL_ID`.

## 2. Delegate to an existing terminal

1. **Send a crisp, self-contained brief**

   Include the goal, exact scope/files, constraints (e.g. read-only vs edit, British English, do not commit/push unless asked), and the output format you want back.

   ```bash
   hc send --if idle --wait --timeout 180 <terminal-id> "<clear task brief>"
   ```

2. **Read the result back**

   ```bash
   hc read <terminal-id> --lines 200
   ```

   If the terminal is still finishing, call `hc wait --timeout 180 <terminal-id>` rather than sleeping in a loop. Increase `--lines` if the reply was longer.

3. **Verify before reporting**

   Treat the worker's reply as an input, not ground truth. Re-check diffs, tests, or claims as appropriate before reporting completion to the user.

## 3. Spawn temporary workers (optional fan-out)

- Start independent helper terminals with clear names:

  ```bash
  hc run --bg --name <worker-name> --cwd <path> <cmd>
  ```

- Wait for children to finish:

  ```bash
  hc wait --children any --timeout 180   # react as each finishes
  hc wait --children all --timeout 180   # wait until all finish
  ```

- Read each worker's output with `hc read <worker-name> --lines 200`. Once reviewed, stop unwanted live helpers with `hc kill <worker-name>` and remove finished records with `hc rm <worker-name>`.

## 4. Quota-aware handover

When switching between harnesses (e.g. Antigravity to Codex) because weekly quota is low:

1. Summarise the goal, completed changes, verified facts, open issues, and exact next step in a short handoff message (or temporary file if long).
2. Send that brief to the target terminal with `hc send --if idle <terminal-id> "<handoff>"`.
3. Confirm delivery via `hc ls --table` or `hc get <terminal-id>`.
