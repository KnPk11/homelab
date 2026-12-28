# AI Node Security

> [!NOTE]
> #AI #Security #SSH #LXC #Proxmox #Infrastructure

## 1. Description

Node-level security architecture, SSH key privilege separation, and context boundary principles for autonomous AI agents running on the `ai-tools` Proxmox LXC ([Proxmox LXC Spec](../00_Infrastructure/proxmox/guests/ai-tools.md)).

## 2. Access Strategy

We utilise a **multi-key** model so privileges stay separated:

1. **Job / automation keys** (passwordless where appropriate): e.g. MikroTik config capture via `svc_backup`, other read-only jobs. **Not** for interactive git or God Mode.
2. **God Mode key** — `~/.ssh/id_ed25519_ai` (comment `svc_ai`): passphrase-protected. Privileged SSH across the homelab (MikroTik `svc_ai`, LXC/VM accounts that trust this key). **Not** left loaded permanently.
3. **Git SSH key** — `~/.ssh/id_ed25519` (comment `git`): passphrase-protected. **GitHub only** (`git@github.com`).
4. **Client / Handset keys**: Generated per-device (`id_ed25519_phone`, `id_ed25519_laptop`) for inbound SSH; private keys are never copied across devices. See [Fleet SSH Key Management Guide](../00_Infrastructure/ssh-key-management.md).

### Unlock Bundle (ai-tools)

TTL helpers load **God Mode + Git SSH** into one agent (default **2 hours**, then auto-unload):

```bash
ai-key-unlock           # passphrase per key; starts 2h TTL
ai-key-status           # which keys loaded / remaining time
# AI or shell work — other shells / Grok need:
#   source ~/.ssh/ai-key-agent.sh
ai-key-lock             # unload both early when done
```

| Detail | Location |
| :--- | :--- |
| Scripts + install | [ai-ssh-key deployment](../../nodes/ai-tools/services/ai-ssh-key/deployment.md) |
| Router-side setup (MikroTik users/firewall) | [MikroTik AI SSH access](../01_Network/mikrotik/ai-ssh-access.md) |

> [!TIP]
> **TTL Tracking**: Use `ai-key-unlock` / `ai-key-lock`, not a bare `ssh-add` in a random terminal. Only the unlock script records TTL state so `ai-key-status` and the cron watchdog work.

## 3. User Permissions

Run Codex, Antigravity, Grok and Herdr as root in `/opt/dev/homelab_repo`. The MikroTik account named `svc_ai` is a remote identity. No local account migration or second checkout is required.

All sessions share the same Linux identity. A root process outside a sandbox can access other root sessions’ files and unlocked credentials. Close unrelated agents and remote sessions before unlocking keys.

## 4. AI Safeguards & Context Boundaries

1. Start in the checkout and check `git status --short`. Preserve existing edits. Use British English and approved providers. Keep credentials, private notes and decrypted data out of prompts, logs and Git.
2. Keep native approvals and the existing deny rules enabled. Review destructive commands, access outside the project and remote changes before execution. A handoff does not extend the task’s authority.
3. Leave keys locked for local work. The operator unlocks SSH or SOPS separately for an authorised task. The SSH helper loads both Git and privileged SSH keys. Run `ai-key-lock` after use. For SOPS use the [separate helper](../../nodes/ai-tools/services/sops-key/deployment.md) and finish with `sops-key-lock`.
4. Review `git status --short`, `git diff` and `git diff --cached` before committing. After upgrades, test edits and approval prompts with disposable files. Use dummy data to test exclusions. Ignore files filter context and cannot restrict a root shell.

### Global harness settings

Configure file access and command permissions once per Linux user in each CLI’s global settings. For root, `~` means `/root`. Keep Git tracking independent of these permissions.

Google Antigravity, OpenAI Codex and xAI Grok may receive SOPS-encrypted files for repository work. Check that sensitive values are encrypted, as SOPS can leave some fields in clear text. Never send plaintext secrets, decrypted output or private keys. Keep filename restrictions in place where they also protect plaintext files. Approval to share ciphertext does not override a denied read.

| Harness | What to retain |
| :--- | :--- |
| [Codex](codex/setup.md#5-safeguards--global-configuration) | The `homelab` profile and command rules. Selecting a built-in sandbox replaces the custom read restrictions. |
| [Antigravity](antigravity/setup.md#5-safeguards--context-boundaries) | File and command denials in `~/.gemini/antigravity-cli/settings.json`. |
| [Grok](grok/setup.md#4-safeguards--permission-rules) | Application denials and command prompts. The OS sandbox is off on this LXC. |

- **NVIDIA Build free key**: Do not attach it to an agent on this node. See [NVIDIA Build data boundary](nvidia-build.md).
- **LM Studio on the gaming PC**: Options for calling it from a CLI. See [LM Studio on the gaming PC](lm-studio/setup.md).

### Auditing

Periodically review the files and permissions available to the AI node to ensure they align with the principle of least privilege. Refer to the [Homelab Security Audit Playbook](../03_Maintenance/security-audit-playbook.md) for scheduled verification procedures.
