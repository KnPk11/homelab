# Gitea Backup Suite

Automated daily backup service for the Gitea container to OMV NFS storage (`/mnt/gitea`). Each successful run keeps the latest seven archives by default (`KEEP_ARCHIVES=7`).

## Components
* `gitea-backup.sh`: Runs `gitea dump`, checks the ZIP locally, encrypts it with age and publishes the verified ciphertext (`gitea_dump_<TIMESTAMP>.zip.age`, mode `0600`) to `/mnt/gitea/`.
* `gitea-backup.service`: Oneshot systemd service running `/usr/local/bin/gitea-backup.sh`.
* `gitea-backup.timer`: Systemd timer firing daily at 02:00:00 UTC (with a randomised delay of up to 10 minutes).
* `install.sh`: Installs the script to `/usr/local/bin/` and enables the systemd timer.

## Installation
Install `age`, `unzip` and `diffutils` on the Docker host first.
```bash
sudo ./install.sh
```

## Manual Backup Run
```bash
sudo systemctl start gitea-backup.service
journalctl -u gitea-backup.service -n 50 --no-pager
```

## Failure alerts

When `gitea-backup.service` enters the failed state, systemd starts `gitea-backup-alert.service`. It sends a Telegram notification through the existing Homelab Watch sender. Successful runs are silent. Check both units when investigating a failure.

```bash
systemctl show gitea-backup.service -p OnFailure
sudo journalctl -u gitea-backup.service -u gitea-backup-alert.service -n 50 --no-pager
```

## Recovery

Use the Master Admin age identity on a trusted recovery machine. Keep it off the Docker host. In a private directory, substitute the actual archive name and identity path.

```sh
umask 077
age -d -i keys.txt -o dump.zip gitea_dump_20261226_020000.zip.age
unzip -t dump.zip
```

Follow the Gitea restore procedure with the decrypted ZIP. A ZIP integrity check does not test a database import. When rotating the master key, update the public recipient in the runner and retain recovery identities for earlier archives.
