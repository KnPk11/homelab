# Codex CLI Setup

> [!NOTE]
> #Codex #OpenAI #CLI #Herdr

## 1. Description

[Codex CLI](https://developers.openai.com/codex/cli/) runs in a terminal on `ai-tools`. Use it over SSH or inside [Herdr](../herdr/setup.md) to review changes, edit files and run tests in a local checkout.

## 2. Install Codex

Use the Linux account you normally use in Herdr. Check that Node.js and npm are available, then install Codex globally from any directory.

```bash
node --version
npm --version
npm install -g @openai/codex
codex --version
```

If the shell cannot find Codex after installation, check that `$(npm prefix -g)/bin` is on your `PATH`.

## 3. Sign in with ChatGPT

Open [ChatGPT Security Settings](https://chatgpt.com/#settings/Security) and turn on **Enable device code sign-in for Codex, Excel, PowerPoint, and Word**. Then run the following command on `ai-tools`.

```bash
codex login --device-auth
```

Open the displayed link in a browser on your own device, sign in and enter the one-time code. If you enabled the setting after a failed attempt, run the command again to obtain a fresh code.

Verify the login in the same terminal.

```bash
codex login status
```

Expect `Logged in using ChatGPT`. If another pane reports that you are signed out, compare `whoami` and `echo "$HOME"` in both panes. See [OpenAI authentication guidance](https://developers.openai.com/codex/auth/) for managed workspace restrictions.

## 4. Start a repository session

Open an SSH shell or Herdr pane and start Codex from the repository root so it can load the [project instructions](../../../AGENTS.md).

```bash
cd /opt/dev/homelab_repo
git status --short
codex
```

Check for existing edits before assigning work. After the session, use `git status --short` to identify new files and `git diff` to review unstaged changes to tracked files.

## 5. Safeguards & Global Configuration

Routine settings (models, themes, and approvals) are managed interactively in Codex rather than maintained as static config templates. Unlike Grok's bubblewrap/Landlock limitation on unprivileged Proxmox LXCs, Codex's Linux sandbox works natively on `ai-tools` (`restricted fs + restricted network`, approval `OnRequest`). Keep global configuration thin — focused on hard secret read denials and cross-project personal preferences (leaving destructive command decisions to the `homelab` sandbox and Codex's interactive/auto-review approvals).

### Read-Only Reviews

For a review that requires no writes or elevated commands, launch Codex from the repository root with the following options:

```bash
codex --sandbox read-only --ask-for-approval never
```

> [!WARNING]
> **Read-Only Flag Overrides Custom Profile**
> 
> Passing `--sandbox read-only` replaces `default_permissions = "homelab"` with the built-in read-only sandbox, which drops the custom `deny`-read rules below (`denied-read rules: 0` in `codex doctor`). Do not assume `/opt/dev/secrets_vault`, `~/.ssh/id_*`, or workspace `.env` files remain blocked in that mode.

### Thin Permission Profile (`~/.codex/config.toml`)

Define a minimal `homelab` permission profile extending `:workspace` to block reads of secrets and SSH private keys whilst keeping `*.env.example` and `*.secret.template` readable:

```toml
default_permissions = "homelab"

[permissions.homelab]
extends = ":workspace"

[permissions.homelab.filesystem]
glob_scan_max_depth = 5
"/run/user/0/herdr-core" = "write"
"/opt/dev/secrets_vault" = "deny"
"/root/.ssh/id_ed25519" = "deny"
"/root/.ssh/id_ed25519_ai" = "deny"
"/root/.ssh/id_ed25519_mt_backup" = "deny"
"/etc/wireguard" = "deny"

[permissions.homelab.network]
enabled = true

[permissions.homelab.network.unix_sockets]
"/run/user/0/herdr-core/default.sock" = "allow"

[permissions.homelab.filesystem.":workspace_roots"]
"**/.env" = "deny"
"**/*.env" = "deny"
"**/*.secret" = "deny"
"**/*.key" = "deny"
"**/*.pem" = "deny"
"**/*.pwd" = "deny"
"**/.secrets" = "deny"
"**/.secrets/**" = "deny"
```

> [!IMPORTANT]
> **Profile Behaviour & Caveats**
> 
> - Do not combine `default_permissions` with legacy `sandbox_mode` or `[sandbox_workspace_write]` settings; permission profiles do not compose with them.
> - On Linux, `glob_scan_max_depth` bounds startup pre-expansion for unbounded `**` deny-read patterns, and glob matches are snapshotted when each sandboxed process starts.
> - Non-existent exact deny paths (such as `/etc/wireguard` when WireGuard is not installed on `ai-tools`) are accepted cleanly without errors or warnings.
> - The `/run/user/0/herdr-core` write rule, `network.enabled = true`, and `unix_sockets` allowlist are required on Linux so `hc` can reach Herdr Core's Unix socket for bidirectional multi-agent orchestration (without `network.enabled = true`, seccomp blocks `AF_UNIX` connections). Note that because Herdr Core runs as `root`, allowing `default.sock` weakens strict filesystem isolation; omit those entries if Codex should not initiate `hc` calls. If multiple concurrent Codex sessions mix up `HC_TERMINAL_ID` via the shared background server, launch Codex with `codex --no-daemon`.

Verify the configuration and sandbox enforcement:

```bash
codex --strict-config doctor
codex sandbox -P homelab -C /opt/dev/homelab_repo -- ls /opt/dev/secrets_vault
codex sandbox -P homelab -- hc ls --table
```

### Global Personal Preferences (`~/.codex/AGENTS.md`)

Keep cross-project personal preferences (such as using British English across all projects and documentation) in `~/.codex/AGENTS.md`, which Codex loads before repository-level `AGENTS.md` files.

### Operational Hygiene

Keep device codes, cached credentials and decrypted secrets out of prompts, terminal captures and Git. Leave privileged SSH and SOPS keys locked during routine development. See [AI Node Security](../security.md) for access procedures.
