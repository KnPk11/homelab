# Gitea Setup

> [!NOTE]
> #Gitea #Docker #Git #ReverseProxy #Infrastructure

## 1. Description

Gitea is a lightweight, self-hosted Git service providing code hosting, code review, issue tracking, and repository management. In this infrastructure, it serves as the central version-control repository across private development workloads.

## 2. Architecture & Network

- **Host Node**: `docker-critical` (`[HOMELAB-IP]`, VM 113)
- **Deployment**: Hardened [Compose service](../../../nodes/docker-critical/services/gitea/deployment.md)
- **Reverse Proxy**: Caddy (`[REVERSE-PROXY-IP]`) terminating TLS 1.3
- **Access Policy**: LAN & VPN only (`access_policy_lan`), enforcing strict 403 blocks against WAN requests
- **Git Transport**:
  - **Built-in Go SSH (`port 2222`)**: Unprivileged (`UID 1000`, `START_SSH_SERVER=true`, no `sshd`, no shell access), restricted at the Proxmox VM 113 firewall, UFW and Docker ingress strictly to `main-lan`, VPN subnets, `vpns`, and `ai-tools` (never exposed to WAN).
  - **Smart HTTP/HTTPS**: Available over LAN/VPN for desktop clients (using OS keychain credential managers) and unattended single-repo automation (`ops` CT 112).

## 3. Storage & Persistence

| Path | Purpose | Backup Policy |
| :--- | :--- | :--- |
| `/srv/gitea` | Persistent data root (repositories, SQLite database, SSH host keys, custom templates) | Nightly atomic `gitea dump` to OMV NFS (`/mnt/gitea`) & daily Proxmox Backup Server (PBS) |
| `/srv/gitea/.env` | Runtime environment secrets (mode `600`) | Managed via SOPS age encryption in GitOps |

## 4. Git Client Authentication

### Interactive Hosts (`ai-tools` & Workstations — Recommended)
Authenticate over LAN/VPN SSH on port `2222` using a dedicated passphrase-protected Git SSH key (avoiding plaintext `~/.git-credentials` files on Linux hosts):

1. Register your public Git key (e.g. `~/.ssh/id_ed25519.pub` on `ai-tools`) in the Gitea Web UI under **Settings → SSH / GPG Keys**.
2. Use the shared `Host gitea` alias from `shared/ssh/config` (`HostName 192.168.50.83`, `Port 2222`, `User git`, `IdentityFile ~/.ssh/id_ed25519`, `IdentitiesOnly yes`):
   ```bash
   git clone git@gitea:<username>/<repository>.git
   ```
3. On `ai-tools`, unlock the key with `ai-key-unlock` (2-hour `ssh-agent` TTL) before pushing.

### Issue & API Automation on `ai-tools` (Split-Credential Model)
Gitea's SSH server only handles Git transport commands (`clone`, `fetch`, `push`) and does not expose REST API endpoints such as issue management. Rather than widening a standing Personal Access Token to include `write:repository` or `all`, `ai-tools` separates code pushes from issue tracking:

- **Git pushes**: Remain gated behind the passphrase-protected SSH key (`~/.ssh/id_ed25519`) unlocked on demand via `ai-key-unlock` (2-hour TTL), keeping a human in the loop before code is pushed.
- **Issue management**: Uses a dedicated, narrowly scoped Personal Access Token (`issue: Read and Write`, optionally `repository: Read`) stored outside `/opt/dev` at `/root/.config/gitea/issue-token.env` (`GITEA_ISSUE_TOKEN=...`, directory `chmod 700`, file `chmod 600`). This keeps the blast radius of a standing on-disk token confined to issue metadata rather than repository code or admin settings.

### Unattended Single-Repo Jobs & Desktop HTTPS
- **Automated single-repo jobs** (e.g. `ops` CT 112): Use a repo-scoped Personal Access Token (stored in a `mode 600` host env file) or a per-repo Gitea **Deploy Key** so blast radius stays confined to that single repository.
- **Windows / macOS desktops** (if preferring HTTPS over SSH): Generate a scoped PAT under **Settings → Applications** and store it in Windows Credential Manager or macOS Keychain rather than plaintext `credential.helper store`.
