# Targeted ClamAV scans

> [!NOTE]
> #ClamAV #NFS #Monitoring

VM 100 scans OMV Shared hourly at :15, Copyparty hourly at :45 and OMV Downloads nightly at 03:40 UTC. FreshClam updates signatures independently. Files remain available before and after scanning. Review findings manually.

## Deployment

1. On scratch-pc apply the two NFS rules in the [firewall script](../../../scratch-pc/scripts/ufw.sh) before broad LAN rules. Install `nfs-kernel-server`. From `nodes/scratch-pc/services/copyparty-scan`, install `copyparty.conf` in `/etc/nfs.conf.d/` and `copyparty.exports` in `/etc/exports.d/`. Restart `nfs-server` and check `exportfs -v`. This host serves only the read-only upload tree to VM 100 using NFSv4 and anonymous permissions.
2. On docker-services ensure the OMV automount, Homelab Watch sender, Python 3, nfs-common, clamav and clamav-freshclam are installed. Remove the legacy combined freshclam and clamscan entry from root's crontab. From this directory run

```bash
systemctl disable --now clamav-freshclam-once.{timer,service}
systemctl enable --now clamav-freshclam.service
install -m 0644 scan.py /usr/local/lib/file-scan.py
install -m 0644 *.service *.timer *.mount *.automount /etc/systemd/system/
systemctl daemon-reload
systemctl enable --now mnt-copyparty.automount
for target in Shared Copyparty Downloads; do
    systemctl start "file-scan@$target.service" || break
done
systemctl start file-scan-health.service
systemctl enable --now file-scan@{Shared,Copyparty,Downloads}.timer file-scan-health.timer
```

## Verification and recovery

Check `journalctl -u 'file-scan*'` and `systemctl list-timers 'file-scan*'`. Each successful scan records its start time in `/var/lib/file-scan-<target>/last-success`. Subsequent runs compare modification and metadata change times. Remove the relevant timestamp for a full rescan. Signature updates alone do not trigger a full rescan.

The scanner ignores symlinks, empty files and MeTube's internal .metube directory. It logs files over 600 MiB as skipped. Archive inspection has a 1 GiB scan limit and ClamAV's engine limits. A detection, reported engine limit or scan error triggers Homelab Watch and retains the previous timestamp. Hourly health checks alert after two hours for hourly scans, 27 hours for Downloads or 72 hours for daily signatures.

To withdraw scanning, disable and stop the four timers, stop running scans and the Copyparty automount and mount. Remove the dedicated export on scratch-pc, reload exports and stop its dedicated NFS server before withdrawing the firewall rules. OMV and Copyparty data are independent of VM snapshots.
