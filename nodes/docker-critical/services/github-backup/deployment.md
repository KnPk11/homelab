# GitHub Backup Service

Automated daily backup suite for GitHub repositories and metadata using [Gickup](https://github.com/cooperspencer/gickup) with a local incremental mirror (`/srv/github-backup/mirror`) packaged into rotating timestamped `.zip.age` archives on OMV NFS storage (`/mnt/github`).

## Components
* `conf.yml`: Gickup backup job specification (sources, filters, structured bare mirrors, wikis, and issue tracking).
* `github-backup.sh`: Runner script ensuring dedicated NFSv4 mount is active, updating `/srv/github-backup/mirror` via `buddyspencer/gickup:ubuntu-0.10.47`, checking the ZIP locally, encrypting with age and publishing `github_backup_<TIMESTAMP>.zip.age` (`0600`) to `/mnt/github/`, and keeping the last `N` archives (`KEEP_ARCHIVES=7`).
* `github-backup.service`: Oneshot systemd service running `/usr/local/bin/github-backup.sh`.
* `github-backup.timer`: Daily systemd timer triggering at 03:00 UTC (staggered 1 hour after Gitea at 02:00 UTC).
* `install.sh`: Deploys configuration to `/srv/github-backup/`, runner to `/usr/local/bin/`, and installs systemd units.

## Administrator access

Connect to `docker-critical` as `debian` for SSH and VS Code. The existing `sudo` group can list the service directory and read the non-secret configuration. Use `sudo` for individual privileged operations. The systemd backup job runs as root and needs Docker access.

| Path | Owner and group | Mode |
| --- | --- | --- |
| `/srv/github-backup/` | `root:sudo` | `0750` |
| `/srv/github-backup/conf.yml` | `root:root` | `0644` |
| `/srv/github-backup/.env` | `root:root` | `0600` |
| `/srv/github-backup/mirror/` | `root:root` | `0700` |
| `/usr/local/bin/github-backup.sh` | `root:root` | `0755` |

These modes prevent ordinary editor processes from opening the token or browsing private repositories. The cloud account has passwordless sudo, so anyone controlling that account can still elevate to root. Keep Docker group membership and sudo policy separate from directory access.

## Deployment & Setup

Configure the [NAS exports](../../../nas/deployment.md#source-control-archives) first. Install `nfs-common`, `age`, `zip`, `unzip` and `diffutils` on the host.

1. Populate runtime environment on `docker-critical`:
   ```bash
   sudo install -d -o root -g root -m 0700 /srv/github-backup
   sudo sh -c 'umask 077; touch /srv/github-backup/.env'
   sudo chmod 0600 /srv/github-backup/.env
   sudo nano /srv/github-backup/.env
   # Set GITHUB_TOKEN here. Keep its value out of Git.
   ```

2. Run installer:
   ```bash
   cd /opt/dev/homelab_repo/nodes/docker-critical/services/github-backup
   sudo ./install.sh
   ```

3. Trigger an immediate one-off backup:
   ```bash
   sudo systemctl start github-backup.service
   journalctl -u github-backup.service -f
   ```

Check `systemctl show github-backup.service -p Result -p ExecMainStatus`, mirror freshness and the new encrypted archive. Enable `systemctl enable --now github-backup.timer` only after validation. Keep a single active timer across the fleet. Check the next scheduled run. Unit failures trigger a Homelab Watch Telegram alert via `github-backup-alert.service`. The critical host secrets scrape includes the runtime token file.

## Recovery

The runner uses the Master Admin public recipient from the fallback rule in `.sops.yaml`. Update the runner when rotating that key and retain old identities until their backups expire. The local mirror remains unencrypted.

On a trusted recovery machine with age installed, copy the archive into a private directory and substitute the actual filenames below.

```sh
age -d -i keys.txt -o restored.zip github_backup_20261226_030000.zip.age
unzip -t restored.zip
```

Keep the master identity off the backup host. The restored ZIP contains plaintext.
