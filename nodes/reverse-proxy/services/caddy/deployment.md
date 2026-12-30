# Caddy Deployment Notes

The primary proxy configuration for the node.

Network topology (backend node IPs and trusted LAN CIDRs) is **hardcoded in the tracked `Caddyfile`** — same approach as the UFW scripts. Secrets and host-specific values (`DOMAIN_NAME`, auth hashes, IPv6 prefix) stay under **`/srv/caddy/`** so the GitOps clone stays disposable.

### Layout

| Path | Role |
| :--- | :--- |
| `.../caddy/Caddyfile` | Tracked config (backend IPs inline; secrets via `{$VAR}`) |
| `.../caddy/Caddyfile.env.example` | Secrets template only |
| `/srv/caddy/caddy.env` | Runtime secrets (`0600` `root:root`, decrypted from SOPS-encrypted `.../caddy/caddy.env`) |
| `.../caddy/caddy.env` | SOPS-encrypted runtime secrets (wrapped for `reverse-proxy` + Master Admin) |
| `/srv/caddy/auth/users.json` | Local Caddy Security identity store (`0600` `caddy:caddy`, decrypted from SOPS-encrypted `.../caddy/users.json`) |
| `.../caddy/users.json` | SOPS-encrypted local identity store backup (wrapped for `reverse-proxy` + Master Admin) |
| `/srv/caddy/Caddyfile.experimental` | Local/experimental sites (not in clone) |
| `/srv/caddy/syncthing-upstream.pem` | Trusted public certificate for the Syncthing GUI upstream |
| `/srv/caddy/Caddyfile` | Symlink → tracked Caddyfile |

### Secrets (`/srv/caddy/caddy.env`)

| Variable | Purpose |
| :--- | :--- |
| `DOMAIN_NAME` | Public base domain for site blocks |
| `GLANCES_HASH` | Basic-auth hash for glances |
| `IPV6_PREFIX` | Trusted IPv6 prefix in private-only matchers |
| `AUTH_JWT_SECRET` | Shared signing/verification secret for Caddy Security JWT tokens |
| `AUTHP_ADMIN_USER` | Initial bootstrap admin username (read only when creating `users.json`) |
| `AUTHP_ADMIN_EMAIL` | Initial bootstrap admin email (read only when creating `users.json`) |
| `AUTHP_ADMIN_SECRET` | Initial bootstrap admin password (read only when creating `users.json`) |

Authentication for `media.{$DOMAIN_NAME}` is handled natively by Copyparty (`owner` and `pub` accounts with `scrypt` hashes and persistent cookies); anonymous `g: *` playback for media extensions remains open with missing files normalised to `404`. Authentication for `wud.{$DOMAIN_NAME}` is handled natively by What's Up Docker 9 (admin credentials in `/srv/whats-up-docker/.env` on `docker-services`).

### Syncthing upstream TLS

Caddy connects to the Syncthing GUI on `ai-tools` over HTTPS and verifies the `ai-tools` hostname. Before validating or starting Caddy, copy the public GUI certificate from `/var/lib/syncthing/.local/state/syncthing/https-cert.pem` on `ai-tools` to an administrator-controlled location on `reverse-proxy`. Keep the GUI private key on `ai-tools`.

Install the copied certificate on `reverse-proxy` and test the connection using that certificate for verification.

```bash
sudo install -o root -g root -m 0644 [COPIED-CERTIFICATE-PATH] /srv/caddy/syncthing-upstream.pem
curl --fail --show-error --silent --output /dev/null \
    --cacert /srv/caddy/syncthing-upstream.pem \
    --resolve ai-tools:8384:192.168.50.105 https://ai-tools:8384/
```

Refresh Caddy's copy if Syncthing renews or regenerates its GUI certificate. Repeat the connection check and reload Caddy to load the new certificate.

### Caddy Security SSO (`auth.{$DOMAIN_NAME}`)

Caddy uses `github.com/greenpau/caddy-security` to provide a centralised, Bitwarden-friendly login portal at `auth.{$DOMAIN_NAME}` with 30-day persistent cookies scoped to `{$DOMAIN_NAME}`.

Pinned build recipe (build in `/tmp/caddy-build` and validate before replacing `/usr/bin/caddy`):

```bash
GOTOOLCHAIN=auto xcaddy build v2.11.9 \
    --with github.com/caddyserver/transform-encoder@v0.0.0-20261214190648-aa38ba9fac31 \
    --with github.com/mholt/caddy-ratelimit@v0.1.0 \
    --with github.com/greenpau/caddy-security@v1.8.1
```

Validate the candidate binary and config before swapping:

```bash
/tmp/caddy-build/caddy list-modules | grep -E '^(security|http\.handlers\.authenticator|http\.authentication\.providers\.authorizer|http\.handlers\.rate_limit|caddy\.logging\.encoders\.transform)$'
(set -a && source /srv/caddy/caddy.env && set +a && /tmp/caddy-build/caddy validate --config /srv/caddy/Caddyfile --adapter caddyfile)
sudo chown -R caddy:caddy /srv/caddy/auth
```

Ensure `/srv/caddy/auth` exists and is writable by the `caddy` user before starting:

```bash
sudo install -d -o caddy -g caddy -m 0700 /srv/caddy/auth
```

- **Bootstrap behaviour**: `AUTHP_ADMIN_USER`, `AUTHP_ADMIN_EMAIL`, and `AUTHP_ADMIN_SECRET` are only read when `/srv/caddy/auth/users.json` does not yet exist. Local usernames must be 3–50 lowercase alphanumeric characters (e.g. `admin`). After the initial `users.json` is created, remove the three `AUTHP_ADMIN_*` lines from `/srv/caddy/caddy.env` so the plaintext bootstrap password is not kept on disk (only `AUTH_JWT_SECRET` is required at runtime). Running `caddy validate` as `root` creates `root`-owned files under `/srv/caddy/auth` and any new log files under `/mnt/logs/current/caddy/{json,plaintext}/`, so restore `caddy:caddy` ownership on both (or delete the generated DB files) before starting `caddy.service`. Password rotation and optional TOTP MFA enrolment are managed afterwards via `https://auth.{$DOMAIN_NAME}/settings`.
- **SOPS restore**: Both `caddy.env` and `users.json` are tracked SOPS-encrypted under `nodes/reverse-proxy/services/caddy/` (wrapped for `reverse-proxy` + Master Admin). Restore them on `reverse-proxy` with:

  ```bash
  sudo sh -c 'sops -d /opt/dev/homelab_repo/nodes/reverse-proxy/services/caddy/caddy.env > /srv/caddy/caddy.env && chmod 600 /srv/caddy/caddy.env && chown root:root /srv/caddy/caddy.env'
  sudo sh -c 'sops -d /opt/dev/homelab_repo/nodes/reverse-proxy/services/caddy/users.json > /srv/caddy/auth/users.json && chmod 600 /srv/caddy/auth/users.json && chown caddy:caddy /srv/caddy/auth/users.json'
  ```

  Re-encrypt after rotating secrets or changing portal passwords/MFA so Git stays in sync.
- **Protecting internal apps**: Pair `import access_policy_lan` with `import require_sso` inside any LAN-only site block.
- **Portal ordering**: Keep `authenticate with homelab_portal` wrapped inside `handle { ... }` on `auth.{$DOMAIN_NAME}` so `access_policy_lan` evaluates first and rejects non-LAN clients with `403`.
- **Backups**: `/srv/caddy/auth/users.json` is also pulled on-demand by `scrape-configs-and-secrets.sh` on `ai-tools`.

### Deployment Strategy

> **Prerequisite:** Node must be bootstrapped via the [reverse-proxy Master Guide](../../deployment.md) so `/opt/dev/homelab_repo` is present and syncing.

1. **Create the secrets file** under the service directory:
   ```bash
   sudo mkdir -p /srv/caddy
   sudo cp /opt/dev/homelab_repo/nodes/reverse-proxy/services/caddy/Caddyfile.env.example /srv/caddy/caddy.env
   sudo chmod 600 /srv/caddy/caddy.env
   # edit /srv/caddy/caddy.env with real DOMAIN_NAME, hashes, IPV6_PREFIX
   ```
   (If you still keep an encrypted `caddy.env` in-repo during migration, decrypt into `/srv/caddy/caddy.env` instead — strip any leftover IP keys; they are no longer read.)
2. **Experimental config** (optional) — keep only under `/srv/caddy/`:
   ```bash
   sudo touch /srv/caddy/Caddyfile.experimental
   ```
3. **Inject secrets into systemd** (network IPs are not env vars anymore):
   ```bash
   sudo mkdir -p /etc/systemd/system/caddy.service.d/
   sudo tee /etc/systemd/system/caddy.service.d/override.conf <<'EOF'
   [Service]
   EnvironmentFile=/srv/caddy/caddy.env
   EOF
   ```
   > **Warning:** Do not pass `--environ` to `caddy run` in `caddy.service` — it dumps every `EnvironmentFile` secret to `journald` on startup.
4. **Install the [Syncthing upstream certificate](#syncthing-upstream-tls)** before loading the tracked Caddyfile.
5. **Symlink tracked Caddyfile only**:
   ```bash
   sudo ln -sfn /opt/dev/homelab_repo/nodes/reverse-proxy/services/caddy/Caddyfile /srv/caddy/Caddyfile
   ```
6. **Apply**:
   ```bash
   sudo systemctl daemon-reload
   sudo systemctl restart caddy
   ```

To change backend node IPs, edit the literals in `Caddyfile` and reload/restart Caddy. To change domain/hashes/IPv6 prefix, edit `/srv/caddy/caddy.env` and restart Caddy.
