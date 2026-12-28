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

Run Codex, Antigravity and Herdr as root in `/opt/dev/homelab_repo` (Grok is currently archived/inactive). The MikroTik account named `svc_ai` is a remote identity. No local account migration or second checkout is required.

All sessions share the same Linux identity. A root process outside a sandbox can access other root sessions’ files and unlocked credentials. Close unrelated agents and remote sessions before unlocking keys.

## 4. AI Safeguards & Context Boundaries

When deploying autonomous AI agents, it is crucial to establish strict boundaries to prevent unintended access to sensitive information. Routine execution modes, models, and UI preferences are managed interactively inside each CLI, whilst global configs are kept thin — holding only hard deny guardrails (and cross-project personal preferences live in `~/.gemini/GEMINI.md` and `~/.codex/AGENTS.md`):

- **Antigravity (`.agignore` & `permissions.deny`)**: Refer to [Antigravity Setup](antigravity/setup.md#5-safeguards--context-boundaries).
- **Codex CLI (`~/.codex/config.toml` & `~/.codex/rules/default.rules`)**: Refer to [Codex CLI Setup](codex/setup.md#5-safeguards--global-configuration).
- **Grok CLI (`~/.grok/config.toml` — Archived / Inactive)**: Refer to [Grok CLI Setup](grok/setup.md#4-safeguards--permission-rules).
- **NVIDIA Build free key**: Do not attach it to an agent on this node. See [NVIDIA Build data boundary](nvidia-build.md).
- **LM Studio on the gaming PC**: Options for calling it from a CLI. See [LM Studio on the gaming PC](lm-studio/setup.md).

### Auditing

Periodically review the files and permissions available to the AI node to ensure they align with the principle of least privilege. Refer to the [Homelab Security Audit Playbook](../03_Maintenance/security-audit-playbook.md) for scheduled verification procedures.
