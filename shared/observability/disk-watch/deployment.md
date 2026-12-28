# Five-minute disk alerts

> [!NOTE]
> #Monitoring #Telegram #Linux

Run `sudo /opt/homelab-repo/shared/observability/disk-watch/deploy.sh` on each enrolled host after GitOps synchronisation. The timer checks `/` on docker-critical, docker-services and lab-vm. On docker-services it also checks `/mnt/appdata` with independent state. The unit uses the existing Homelab Watch environment file and stores samples under `/var/lib/disk-watch`.

Usage at 75% warns once, 85% repeats daily and 92% repeats hourly. A drop of at least 5 GiB in an hour also triggers high severity. Less than 4 GiB available triggers critical severity. Recovery requires less than 70% usage and both additional conditions clear.

Check `systemctl list-timers disk-watch.timer` and `journalctl -u disk-watch.service`. Run `python3 test_disk_watch.py` here to exercise synthetic alerts without sending messages.
