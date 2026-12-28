# Grok CLI Setup

> [!NOTE]
> #Grok #AI #AgenticAi #CLI #LXC

## 1. Description

Grok CLI (`grok`) is xAI's terminal-based coding and infrastructure agent deployed on the `ai-tools` node.

## 2. Infrastructure Setup

Please refer to the [Proxmox LXC Spec](../../00_Infrastructure/proxmox/guests/ai-tools.md) for the specific resource allocation and provisioning details for this node, and [AI Node Security](../security.md) for SSH key management.

## 3. Installation & Usage

1. **Install Grok CLI**:
   
   ```bash
   curl -fsSL https://x.ai/cli/install.sh | bash
   ```

2. **Authenticate**:
   
   Type `grok` in your terminal and authenticate using the provided code through the xAI website.

3. **Usage**:
   
   - Run the agent using the `grok` command.
   - Use the `/model` command to set the required model (e.g., Grok 4.x).
   - Use the `/usage` command to check model usage.

## 4. Safeguards & Permission Rules

Follow the [shared safeguards](../security.md#4-ai-safeguards--context-boundaries). Configure file and command permissions globally for the CLI user in `~/.grok/config.toml`. Keep personal preferences in `~/.grok/rules/global.md`.

Start with normal approvals. Use Plan for inspection. The custom sandbox failed to start on this LXC, so the configuration uses application-level checks. Shell processes still run as root.

### `~/.grok/config.toml` Setup

```toml
[tools]
respect_gitignore = true

[permission]
deny = [
  "Read(**/.env)",
  "Read(**/*.env)",
  "Read(**/*.secret)",
  "Read(**/*.key)",
  "Read(**/*.pem)",
  "Read(**/*.pwd)",
  "Read(**/.secrets)",
  "Read(**/.secrets/**)",
  "Read(/opt/dev/secrets_vault/**)",
  "Read(/srv/**/.env)",
  "Read(/srv/**/*.env)",
  "Read(/srv/**/*.secret)",
  "Read(/srv/**/*.key)",
  "Read(/srv/**/*.pem)",
  "Read(/srv/**/*.pwd)",
  "Read(/srv/**/.secrets)",
  "Read(/srv/**/.secrets/**)",
  "Edit(**/.env)",
  "Edit(**/*.env)",
  "Edit(**/*.secret)",
  "Edit(**/*.key)",
  "Edit(**/*.pem)",
  "Edit(**/*.pwd)",
  "Edit(**/.secrets)",
  "Edit(**/.secrets/**)",
  "Edit(/opt/dev/secrets_vault/**)",

  # SSH identity: deny reads of id_* (includes id_*.pub) and any edit under .ssh
  "Read(/root/.ssh/id_*)",
  "Read(**/.ssh/id_*)",
  "Edit(/root/.ssh/**)",
  "Edit(**/.ssh/**)",

  # WireGuard configs hold inline private keys. Reads are denied; edits follow the permission mode.
  "Read(/etc/wireguard/**)",

  # Common rm / git spellings. Gaps are listed under Safeguard Details.
  "Bash(rm -rf *)",
  "Bash(rm -fr *)",
  "Bash(rm -r -f *)",
  "Bash(rm -r /*)",
  "Bash(git push *--force*)",
  "Bash(git push *-f *)",
  "Bash(git push *-f)",
  "Bash(git reset --hard*)",
]

[sandbox]
profile = "off"
```

File rules and command prefixes cover specific operations. They cannot prevent arbitrary code running as root from accessing files. Review shell commands even when deny rules are configured.
