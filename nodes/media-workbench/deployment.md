# Media workbench

> [!NOTE]
> #Proxmox #Copyparty #QuickSync #Monitoring

CT 116 on pve2 is an unprivileged Debian 13 guest at 192.168.50.116/24 on vmbr0. Allocate four cores, 4096 MiB RAM, 512 MiB swap and a 24 GiB local-lvm root disk. Enable on boot, guest firewall and backup job `backup-pve2-pbs-linux`. Use gateway 192.168.50.1 and DNS 192.168.50.102. The [firewall generator](../../shared/proxmox/firewall.sh) restricts web traffic to Caddy and allows scanner SSH from VM 100.

## Restore

1. Restore CT 116 from PBS. Recreate the [host collector](../pve2/services/media-gpu/deployment.md) first. Check `dev0` is `/dev/dri/renderD128,gid=44,mode=0660` and `mp0` is `/var/lib/sys-stats-gpu,mp=/mnt/host-gpu,ro=1,backup=0`. Keep private OMV files outside this guest.
2. Keep nesting off. Install [lxc-mount.conf](lxc-mount.conf) as a drop-in for tmp.mount, run-lock.mount and dev-mqueue.mount. Debian uses the root filesystem for /tmp and the existing /run tmpfs for locks. Check permissions 1777 on both directories.
3. Keep the real web-apps checkout under /opt/dev. Run [sys-stats](services/sys-stats/sys-stats.service) as k with python3-psutil on port 10482. Watch gpuScope in /api/stats. CPU and memory describe this guest. GPU figures cover pve2 when the source is host.
4. Restore /opt/dev/web-apps-private/copyparty, /home/k/.config/copyparty, the installed hooks in /usr/local/bin and Copyparty units together. Keep copyparty.conf mode 0600. Use /srv/scan-jail/uploads as the local volume in the configuration and hooks, with media-drop symlinked there for compatibility. Keep the jail root owned by root and uploads owned by k. Ensure k can write /var/log/copyparty-vrchat.log. Enable copyparty.service and the copyparty-lifetime and copyparty-prune timers.
5. Install [the SFTP rules](services/copyparty/80-scan.conf) under /etc/ssh/sshd_config.d. The scan-reader account has home / and no login shell. Install the VM 100 scanner public key at /etc/ssh/authorised/scan-reader. Check sshd -t and [test scanning](../docker-services/services/clamav/deployment.md). Only the upload directory lives inside the jail.
6. Update `custom_ui.html` and `/usr/local/bin/copyparty-vrchat-hook.sh` from the `web-apps` `copyparty-media-gateway` directory on deployment (adjusting `MEDIA_ROOT` to `/srv/scan-jail/uploads` and paths to `/opt/dev/web-apps-private/copyparty` in the installed hook). Upload bars, drag-and-drop prompts, and the right-click context menu support H.264 MP4 video conversion (`720p`, `1080p`, `1440p` 2K) with Intel Quick Sync (`h264_qsv -low_power 1`) or CPU (`libx264`), preserving original files as `<name>-<res>-<gpu|cpu>.mp4` via a serialised queue lock.

## Checks and rollback

Install ffmpeg, vainfo, intel-media-va-driver and libmfx-gen1.2. Verify k belongs to video. Check the QSV path with a short synthetic job.

```bash
runuser -u k -- vainfo --display drm --device /dev/dri/renderD128
runuser -u k -- ffmpeg -v error -qsv_device /dev/dri/renderD128 -f lavfi -i testsrc2=size=1920x1080:rate=60 -vf format=nv12 -t 10 -c:v h264_qsv -low_power 1 -flags +qscale -global_quality 24 -f null -
```

Check the login page and authenticated browser through Caddy. Keep anonymous playback restricted to direct links. For rollback stop writes and expiry timers, reconcile new uploads and databases, restore the previous scan source and Caddy routes through GitOps and start only one copy of each application.
