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

## Safeguards

For a review that requires no writes or elevated commands, launch Codex from the repository root with the following options.

```bash
codex --sandbox read-only --ask-for-approval never
```

Read-only mode still allows file reads. Keep device codes, cached credentials and decrypted secrets out of prompts, terminal captures and Git. Leave privileged SSH and SOPS keys locked during routine development. See [AI Node Security](../security.md) for access procedures.
