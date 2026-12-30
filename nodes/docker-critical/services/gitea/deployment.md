# Gitea Deployment

## Overview
Gitea is deployed on `docker-critical` (`192.168.50.83`) as a hardened Docker Compose stack managed via Portainer, reverse-proxied exclusively over LAN and VPN by Caddy (`192.168.50.101`). Built-in Go SSH runs unprivileged on LAN port `2222` (`START_SSH_SERVER=true`) so Git clients on trusted LAN/VPN subnets can push using the TTL-gated Git SSH key (`~/.ssh/id_ed25519`) without standing HTTPS tokens.

## Directory Structure
- **Persistent Data & Repositories**: `/srv/gitea` (mapped to `/data` in container, owned by `1000:1000`)
- **Runtime Environment**: `/srv/gitea/.env` (mode `600`)
- **Docker Network**: project default bridge

## Deployment Steps

1. Decrypt runtime environment file on the host:
   ```bash
   cd /opt/homelab-repo/nodes/docker-critical/services/gitea
   sudo ./deploy-app.sh
   ```
2. Deploy or update stack in Portainer:
   - Set `GITEA__server__DOMAIN` and `GITEA__server__ROOT_URL` from the decrypted environment on VM 113. Keep automatic updates disabled.
   - **Name**: `gitea`
   - **Repository URL**: `https://github.com/KnPk11/homelab`
   - **Compose path**: `nodes/docker-critical/services/gitea/docker-compose.yml`
3. Verify SSH access on a fresh install (existing `gitea dump` / `/srv/gitea` restores already preserve registered public keys and `/data/gitea/ssh/` host keys):
   - Register the `ai-tools` Git public key (`~/.ssh/id_ed25519.pub`) in Gitea under **Settings → SSH / GPG Keys**.
   - Test from `ai-tools` after `ai-key-unlock`: `ssh -T gitea`.

## Automated Backups

The [backup runner](backup/README.md) encrypts each `gitea dump` with age before publication to OMV NFS storage (`/mnt/gitea`).
Install `nfs-common`, `age` and `unzip`. The [NAS export](../../../nas/deployment.md#gitea-archives) mounts at `/mnt/gitea` on demand.

To install or refresh the backup timer:
```bash
cd /opt/homelab-repo/nodes/docker-critical/services/gitea/backup
sudo ./install.sh
```
