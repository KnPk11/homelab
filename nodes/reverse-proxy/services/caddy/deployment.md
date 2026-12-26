# Caddy Deployment Notes

The primary proxy configuration for the node.

Network topology (backend node IPs and trusted LAN CIDRs) is **hardcoded in the tracked `Caddyfile`** — same approach as the UFW scripts. Secrets and host-specific values (`DOMAIN_NAME`, auth hashes, IPv6 prefix) stay under **`/srv/caddy/`** so the GitOps clone stays disposable.

### Layout

| Path | Role |
| :--- | :--- |
| `.../caddy/Caddyfile` | Tracked config (backend IPs inline; secrets via `{$VAR}`) |
| `.../caddy/Caddyfile.env.example` | Secrets template only |
| `/srv/caddy/caddy.env` | Real secrets (not in clone) |
| `/srv/caddy/Caddyfile.experimental` | Local/experimental sites (not in clone) |
| `/srv/caddy/syncthing-upstream.pem` | Trusted public certificate for the Syncthing GUI upstream |
| `/srv/caddy/Caddyfile` | Symlink → tracked Caddyfile |

### Secrets (`/srv/caddy/caddy.env`)

| Variable | Purpose |
| :--- | :--- |
| `DOMAIN_NAME` | Public base domain for site blocks |
| `GLANCES_HASH` | Basic-auth hash for glances |
| `IPV6_PREFIX` | Trusted IPv6 prefix in private-only matchers |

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

### Deployment Strategy

> **Prerequisite:** Node must be bootstrapped via the [reverse-proxy Master Guide](../../deployment.md) so `/opt/homelab-repo` is present and syncing.

1. **Create the secrets file** under the service directory:
   ```bash
   sudo mkdir -p /srv/caddy
   sudo cp /opt/homelab-repo/nodes/reverse-proxy/services/caddy/Caddyfile.env.example /srv/caddy/caddy.env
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
4. **Install the [Syncthing upstream certificate](#syncthing-upstream-tls)** before loading the tracked Caddyfile.
5. **Symlink tracked Caddyfile only**:
   ```bash
   sudo ln -sfn /opt/homelab-repo/nodes/reverse-proxy/services/caddy/Caddyfile /srv/caddy/Caddyfile
   ```
6. **Apply**:
   ```bash
   sudo systemctl daemon-reload
   sudo systemctl restart caddy
   ```

To change backend node IPs, edit the literals in `Caddyfile` and reload/restart Caddy. To change domain/hashes/IPv6 prefix, edit `/srv/caddy/caddy.env` and restart Caddy.
