# Five-minute disk alerts

> [!NOTE]
> #Monitoring #Telegram #Linux

Run `sudo /opt/dev/homelab_repo/shared/observability/disk-watch/deploy.sh` on each enrolled host after GitOps synchronisation. The timer checks `/` on docker-critical, docker-data, docker-services, lab-vm and media-workbench. On docker-services, legacy installations also check `/mnt/appdata` while it is mounted. The unit uses the existing Homelab Watch environment file and stores samples under `/var/lib/disk-watch`.

Usage at 75% warns once, 85% repeats daily and 92% repeats hourly. A drop of at least 5 GiB in an hour also triggers high severity. Less than 4 GiB available triggers critical severity. Recovery requires less than 70% usage and both additional conditions clear.

Check `systemctl list-timers disk-watch.timer` and `journalctl -u disk-watch.service`. Run `python3 test_disk_watch.py` here to exercise synthetic alerts without sending messages.

The deploy script installs the program under `/usr/local/lib/homelab`. Re-run it after updates. If the target checkout has diverged, export only this directory from the verified upstream commit using `git archive` into a temporary directory and run its deploy script there. Preserve the existing checkout.
