# Windows access to encrypted backups

> [!NOTE]
> #NAS #Backups #SMB

The Gitea, GitHub and web app jobs publish encrypted archives with mode `0600`. Every five minutes the NAS runs `backup-reader.service` as `srv-media` to grant `k` a read-only ACL for Windows offsite copies. It selects single-link regular files owned by that account with the expected directory, timestamped name and initial mode. The ACL mask changes the displayed mode to `0640` while the owning group retains no access.

## Deployment

After syncing the NAS, run as root on the NAS.

```bash
cd /opt/dev/homelab_repo/nodes/nas/services/critical-backups
install -m 0644 backup-reader.service backup-reader.timer /etc/systemd/system/
systemctl daemon-reload
systemctl enable --now backup-reader.timer
systemctl start backup-reader.service
systemctl list-timers backup-reader.timer
```

Check an archive with `getfacl` and confirm `user:k:r--`. Disabling the timer leaves existing ACLs intact.
