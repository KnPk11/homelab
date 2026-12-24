# OliveTin Security Model

> [!NOTE]
> #OliveTin #Security #LeastPrivilege #ReverseProxy

## 1. Threat Model

Because OliveTin invokes privileged host commands (`cscli`, `fail2ban-client`, and widget history scrubbing), compromise of the web UI or command arguments must never escalate into arbitrary command execution or WAN exposure.

## 2. Defence-in-Depth Layers

| Layer | Control | Purpose |
| :--- | :--- | :--- |
| **Network binding** | `listenAddressSingleHTTPFrontend: 127.0.0.1:1337` | Prevents direct access on LAN interfaces; all traffic must traverse Caddy. |
| **Reverse-proxy ACL** | Caddy `access_policy_lan` + opaque subdomain (`ctrl.[DOMAIN]`) | Rejects all WAN traffic with HTTP `403` and avoids advertising tool names in DNS/CT logs. |
| **Native authentication** | `authRequireGuestsToLogin: true`, Argon2id hashed credentials, `defaultPermissions: false`, explicit `admin_acl` | Protects against untrusted devices or guests on the local network. |
| **Process isolation** | Systemd drop-in running as unprivileged `olivetin` user (`nologin` shell) | Prevents OliveTin from running as `root` or modifying `/etc/OliveTin/config.yaml` (`0640 root:olivetin`). |
| **Command-injection protection** | `exec:` array invocations (never `shell:`) with strict `'regex:^[0-9a-fA-F:.]+$'` IP validation enforced both by OliveTin and inside `unban-ip.sh` | Eliminates shell metacharacter injection at two independent layers. |
| **Least-privilege escalation** | Root-owned scripts (`0755`) under `/usr/local/bin/` with a narrow `/etc/sudoers.d/olivetin-unban` rule | Limits privilege escalation strictly to `list-banned.sh` and `unban-ip.sh`. |

## 3. Credential Handling

- Password hashes are never stored in plaintext in Git; `/srv/olivetin/olivetin.env` is tracked as a SOPS `age`-encrypted file in GitOps and deployed with mode `0600`.
- Password rotation via `set-olivetin-password.sh` reads input silently and pipes the secret over `stdin` to `127.0.0.1:1337/api/PasswordHash` (or local `argon2` CLI fallback), avoiding shell history and process `argv` exposure.
