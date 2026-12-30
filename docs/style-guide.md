# Homelab Documentation Style Guide

This guide ensures consistency across all documentation in the homelab repository.

## 1. Headings & Structure
- **H1 (#)**: Every document MUST start with exactly one H1 for the document title (Better for GitHub previews).
- **Metadata & Tags**: Place the tags callout immediately AFTER the H1 title.
  - Use the `[!NOTE]` callout type.
  - Keywords (NOTE, TIP, WARNING, etc.) must be **ALL CAPS**.
  - Put hashtags only on the next line (no `**Tags:**` label — the `#…` tokens are self-explanatory).
  - Format:
    ```markdown
    > [!NOTE]
    > #Tag1 #Tag2
    ```
  - Always use **PascalCase** for tags (capitalised; no spaces or underscores).
- **H2 (##) & H3 (###)**: Major sections (e.g., Installation, Configuration, Storage).
- **Heading Continuity**: Never skip header levels (e.g., do not follow an H1 with an H3). Each level must be nested logically.
- **Sequential Steps**: Setup or installation steps that must be followed in order MUST use numbered subheadings (e.g., `## 1. Installation`, `## 2. Configuration`) to visually imply a "Happy Path" and ensure resumability. 
  - **Subheading Numbering (H3)**: Only number H3 subheadings (e.g., `### 1.1 Step`) if the process is exceptionally long and requires deep nesting for clarity. For most services, keep H3 subheadings unnumbered to avoid implying that alternative paths (e.g., Docker vs. Bare-metal) are sequential steps.
  - Reference or troubleshooting sections should remain unnumbered.
- **Horizontal Rules (`---`)**: Use sparingly. Do NOT place horizontal rules between standard H2 sections. They should only be reserved for separating completely distinct conceptual blocks, such as an Appendix or a Troubleshooting guide at the end of a document.
- **Section Spacing**: Maintain a compact style. Use exactly **ONE blank line** between the H1 title, the Tags callout, and the first major heading.

## 2. Callouts (Admonitions)
Use GitHub-style callouts for highlights. Keywords must be uppercase.
Supported GitHub alert types: `[!NOTE]`, `[!TIP]`, `[!IMPORTANT]`, `[!WARNING]`, `[!CAUTION]`.

### Hybrid Titling Rule:
- **Spacing**: ALWAYS place the content on a new line after the callout type (e.g., `> [!NOTE]` followed by a newline).
- **Short Titles**: If the title is short, place it on the next line using a colon.
  - *Example*:
    ```markdown
    > [!NOTE]
    > **Firewall**: Ensure port 514 is open.
    ```
- **Long Titles**: If the title is long or requires emphasis, place it on its own line followed by a blank line and then the content.
  - *Example*:
    ```markdown
    > [!WARNING]
    > **Proxmox Snapshot Flag**
    > 
    > To prevent data loss...
    ```

## 5. Code Blocks
Always specify the language for syntax highlighting.
```bash
sudo apt update
```

### 5.1 Block Spacing & Lists
- **Blank Lines**: ALWAYS include exactly one blank line between descriptive text and a code block to ensure clean parsing and readability.
- **List Alignment**: When a code block is inside a list, ensure the code block fences (`` ``` ``) are aligned with the first character of the text in the list item, preceded by a blank line.
  - **Numbered Lists (`1. `)**: Use exactly **3 spaces** of indentation.
  - **Bulleted Lists (`- `)**: Use exactly **2 spaces** of indentation.
  - *Example*:
    ````markdown
    1. **Step Name**
       
       ```bash
       command-here
       ```
    ````

### 5.2 List Spacing (Compact vs. Loose)
- **Compact Lists**: For simple lists of short items or single sentences, do NOT include blank lines between items. This maintains a clean and professional look.
- **Loose Lists**: Include exactly one blank line between list items only if the items contain multiple paragraphs, sub-lists, or code blocks. This provides necessary visual separation for complex content.
- **Consistency**: Do not mix compact and loose styles within the same list level. If one item requires a blank line for a code block, all items in that list should follow the loose style to maintain consistent vertical rhythm.

## 6. Tables
Use tables for comparing options or listing configuration parameters.

| Option | Recommendation | Description |
| :--- | :--- | :--- |
| Feature | ✅ Enabled | Why it is enabled |
| Legacy | ❌ Disabled | Why it is disabled |

## 7. Data Sanitisation
Before committing, ensure all sensitive or personal information is replaced with generic placeholders.
- **Format**: Use square brackets and uppercase for user-specific variables (e.g., `[DISK-UUID]`, `[PERSONAL-USER]`).
- **Project/Repo Names**: Replace personal branding (e.g., "MyBrand") with generic terms like "Homelab" or "MyLab".
- **Usernames**: Replace your real username with `[USER]` or `[PERSONAL-USER]`.
- **UUIDs/Secrets**: Use `[DISK-UUID]`, `[VOLUME-ID]`, or `[SECRET]`.
- **IP Addresses**:
  - **Documentation** (`docs/`): Use generic internal ranges (e.g., `192.168.1.x`) for general examples, and bracketed placeholders (e.g., `[SERVICE-IP]`, `[CADDY-IP]`) for specific nodes. This keeps guides universal.
  - **Operational Scripts** (`nodes/`, `shared/`): Internal RFC 1918 addresses (e.g., `192.168.50.x`) may be committed in plain text. These are not secrets and encrypting them adds operational friction without security benefit. Use named variables at the top of scripts for clarity (e.g., `CADDY_IP="192.168.50.101"`).
  - **Canonical Reference**: `inventory.yml` and `shared/ssh/config` are the single sources of truth for node IP assignments.
- **Domain Names**: Use `.home`, `.local`, or `example.com`.

## 8. Testing & Verification
Prefer keeping extended testing and verification notes to ensure configurations can be validated in the future.
- **Formatting**: If the original verification steps are too messy or contain excessive comments, condense them into a clean, step-by-step format while retaining all critical comments and expected outcomes.
- **Tooling**: Include specific `nmap`, `curl`, or `ping` commands used for verification.

## 9. Language & Spelling
- **Locale**: Use **British English** for all documentation.
  - *Examples*: `utilise` (not utilize), `organise` (not organize), `colour` (not color), `centre` (not center).

## 10. Service Documentation
- **Placement Decision Rule (`docs/02_Services/` vs `nodes/`)**:
  - **Standalone applications & web services** (services with a UI, API, authentication model, or cross-host architecture — e.g. Gitea, CrowdSec, OliveTin, Vaultwarden) MUST have **both**:
    1. `docs/02_Services/<service>/setup.md` (and optional `security.md`): sanitised, high-level architecture, network/auth model, and storage/backup policy. Avoid duplicating low-level config files or deploy commands that live in `nodes/` so documentation does not drift (see `docs/02_Services/gitea/setup.md` as the reference example).
    2. `nodes/<host>/services/<service>/deployment.md`: concrete, host-specific disaster-recovery runbook (real RFC 1918 IPs, `/srv/<service>/` secrets, deploy command, verification).
  - **Small host-specific ops/automation glue** (cron/timer scripts, alert relays, DDNS updaters, log processors — e.g. `namecheap-ddns`, `homelab-watch`, `web-compromise-watch`) belong **only** under `nodes/<host>/services/<service>/deployment.md` — do not create a `docs/02_Services/` directory for them.
  - **Directory Name Alignment**: Use the same lowercase `kebab-case` directory name under `docs/02_Services/` and `nodes/<host>/services/` whenever practical.
- **File Separation**: Keep `setup.md` and `security.md` as separate files for each service when the security model warrants dedicated detail.
- **Required Sections**: Every service setup guide MUST include a `## 1. Description` section immediately after the Tags callout to provide a concise overview of the service's functionality.
- **Exception**: If the security section is very small and simple, it may be included within the `setup.md` file to avoid unnecessary file clutter.

## 11. Project Workflow & Secrets
- **Documentation & GitOps Alignment**: Architecture guides in `docs/` stay sanitised (`[DOMAIN]`, `[HOST-IP]`, placeholders), while operational scripts, Compose stacks, and host runbooks live in `nodes/` and deploy via GitOps (`sync-nodes`).
- **Script History**: Use Git commit history for versioning operational scripts and configs rather than keeping duplicate `_v1` / `_v2` copies alongside active files.
- **SOPS Integration**: Tracked operational secret files in `nodes/` (`.env`, `.secret`, `.pwd`, `.json`) are encrypted in-place using **SOPS (Secrets OPerationS)** with per-node `age` recipient keys (and Master Admin fallback) defined in `.sops.yaml`. Live runtime paths under `/srv/<service>/` hold the decrypted files at deploy time.

## 12. Node Bootstrap & Deployment Runbooks (`nodes/`)
Operational guides under `nodes/` act as concrete disaster recovery runbooks. They bridge the gap between sanitised architecture (`docs/`) and host runtime reality.

### 12.1 Canonical Headings & Ground Truth Metadata
- **H1 Title**: Every node master guide MUST use the canonical hostname matching its directory: `# <hostname>: Master Bootstrap Guide`. Do NOT append arbitrary IP octets or VM IDs (e.g., avoid `# OMV-90` or `# Caddy-101`) to prevent collisions between IP addresses and Proxmox guest IDs.
- **Metadata Callout**: Directly beneath the H1 title, include a standardised 1-line metadata block providing immediate context:
  ```markdown
  > **Hostname:** `reverse-proxy` | **IP:** `192.168.50.101` | **Proxmox:** CT 104 | **Type:** Proxmox LXC (Caddy / Ingress)
  ```
  *(For bare-metal nodes, use `**Proxmox:** Host (Hypervisor)` or `**Proxmox:** N/A (Bare-Metal)`).*

### 12.2 Multi-Service Hubs vs Single-Purpose Appliances
To prevent unnecessary nesting ceremony while keeping complex hosts organised, use the appropriate model based on node role:

1. **Multi-Service Hubs** (`ops`, `docker-services`, `reverse-proxy`, `ai-tools`, `pve1`, `lab-vm`, `k8s`):
   - **Structure**: Two-Tier Hub & Spoke.
   - The top-level `nodes/<node>/deployment.md` serves as the orchestrator and routing table.
   - Individual services live in `nodes/<node>/services/<service>/deployment.md` covering ports, `/srv/<service>/` secrets, deploy commands, and verification commands.
2. **Single-Purpose Appliances** (`pulse`, `pbs`, `vpns`, `nas`, `dns`, `syslog`):
   - **Structure**: Flattened Single-Runbook.
   - The node *is* the service. The entire operational runbook lives directly in `nodes/<node>/deployment.md`.
   - Do NOT create redundant `services/<app>/deployment.md` sub-folders.
   - Operational checklists in `deployment.md` link to `docs/` at the bottom for architectural context without duplicating long explanatory text.

### 12.3 Mandatory Master Guide Sections (`nodes/<hostname>/deployment.md`)
Every master node guide must include:
1. **System Bootstrap**: Link to the Universal Node Bootstrap Guide and on-demand GitOps synchronisation (`sync-nodes`).
2. **Secrets Inventory**: Explicit list of host-local `.env` files, SOPS keys, or firewall credentials required before services start.
3. **Runbook / Services Table**: Actionable deployment commands or links to service runbooks.
4. **Health Verification**: One-line status commands (`systemctl status`, `curl`, `docker compose ps`).

### 12.4 Tier-2 Service Runbooks (`nodes/<node>/services/<service>/deployment.md`)
Service-specific runbooks on multi-service hubs must follow these rules:
1. **Prerequisite Callout**: Explicitly state that the host OS must already be bootstrapped:
   ```markdown
   > **Prerequisite:** Host bootstrapped via the [<hostname> Master Guide](../../deployment.md).
   ```
2. **No Redundant Host Actions**: Never duplicate host OS bootstrap instructions (e.g. installing base `git`/`rsync`, cloning `/opt/dev/homelab_repo`, or GitOps sync tooling).
3. **Focus Areas**: Focus exclusively on service-specific concerns: port mappings, systemd units or compose definitions, decryption of `/srv/<service>/` secrets, service restart, and live endpoint verification.

## 13. File & Directory Naming Conventions

To maintain strict uniformity across the repository:

### 13.1 Directory Naming
- **Documentation Categories (`docs/XX_PascalCase`)**: Top-level documentation directories use a 2-digit index followed by an underscore and `PascalCase` (e.g. `00_Infrastructure`, `01_Network`, `02_Services`, `05_AI_Tools`). This functions as an ordered chapter index in file navigators.
- **Node Directories (`nodes/<hostname>/`)**: Strictly lowercase `kebab-case` matching the canonical RFC 1123 hostname (e.g. `ai-tools`, `docker-services`, `scratch-pc`).
- **Service Directories**: All service directories across `docs/` and `nodes/` strictly use lowercase `kebab-case` (e.g. `adguard-home`, `telegram-terminal`, `configs-and-secrets-backup`).

### 13.2 File Naming
- **Markdown Files**: All documentation files must strictly use lowercase `kebab-case.md` (e.g. `style-guide.md`, `universal-node-bootstrap.md`, `ssh-key-management.md`, `setup.md`, `deployment.md`).
- **Shell Scripts**: All operational and shared scripts must strictly use lowercase `kebab-case.sh` (e.g. `auto-pull-repo.sh`, `sync-nodes.sh`, `ai-key-unlock.sh`, `deploy-app.sh`).

