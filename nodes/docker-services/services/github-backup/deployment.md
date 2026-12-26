# GitHub Backup Service

Automated daily backup suite for GitHub repositories and metadata using [Gickup](https://github.com/cooperspencer/gickup) with a local incremental mirror (`/srv/github-backup/mirror`) packaged into rotating timestamped `.zip.age` archives on OMV NFS storage (`/mnt/nas/Apps/github_backups`).

## Components
* `conf.yml`: Gickup backup job specification (sources, filters, structured bare mirrors, wikis, and issue tracking).
* `github-backup.sh`: Runner script ensuring `/mnt/nas` autofs mount is active, updating `/srv/github-backup/mirror` via `buddyspencer/gickup:ubuntu-0.10.47`, checking the ZIP locally, encrypting with age and publishing `github_backup_<TIMESTAMP>.zip.age` (`0600`) to `/mnt/nas/Apps/github_backups/`, and keeping the last `N` archives (`KEEP_ARCHIVES=7`).
* `github-backup.service`: Oneshot systemd service running `/usr/local/bin/github-backup.sh`.
* `github-backup.timer`: Daily systemd timer triggering at 03:00 UTC (staggered 1 hour after Gitea at 02:00 UTC).
* `install.sh`: Deploys configuration to `/srv/github-backup/`, runner to `/usr/local/bin/`, and enables systemd units.

## Deployment & Setup

Install `age`, `zip`, `unzip` and `diffutils` on the host.

1. Populate runtime environment on `docker-services` (`192.168.50.95`):
   ```bash
   sudo mkdir -p /srv/github-backup
   sudo nano /srv/github-backup/.env
   # GITHUB_TOKEN=github_pat_...
   sudo chmod 600 /srv/github-backup/.env
   ```

2. Run installer:
   ```bash
   cd /opt/homelab-repo/nodes/docker-services/services/github-backup
   sudo ./install.sh
   ```

3. Trigger an immediate one-off backup:
   ```bash
   sudo systemctl start github-backup.service
   journalctl -u github-backup.service -f
   ```

## Recovery

The runner uses the Master Admin public recipient from the fallback rule in `.sops.yaml`. Update the runner when rotating that key and retain old identities until their backups expire. The local mirror remains unencrypted. Only encrypted archives rotate, so review legacy ZIPs separately after testing recovery.

On a trusted recovery machine with age installed, copy the archive into a private directory and substitute the actual filenames below.

```sh
age -d -i keys.txt -o restored.zip github_backup_20261226_030000.zip.age
unzip -t restored.zip
```

Keep the master identity off the backup host. The restored ZIP contains plaintext.
