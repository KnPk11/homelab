# Intel GPU monitoring

> [!NOTE]
> #Intel #Proxmox #Monitoring

The dedicated sys-stats-gpu user reads i915 busy counters with CAP_PERFMON. The helper samples each engine every two seconds and atomically publishes percentages under /var/lib/sys-stats-gpu. The [workbench](../../../media-workbench/deployment.md) reads this directory through a read-only bind mount. The busiest engine supplies the headline percentage. Concurrent engine usage can overlap.

From this directory on pve2 after syncing the repository, run

```bash
id sys-stats-gpu || useradd -r -M -s /usr/sbin/nologin sys-stats-gpu
install -Dm644 gpu_sampler.py /usr/local/lib/sys-stats/gpu_sampler.py
install -m644 sys-stats-gpu.service /etc/systemd/system/
systemctl daemon-reload
systemctl enable --now sys-stats-gpu
systemctl restart sys-stats-gpu
sleep 3
cat /var/lib/sys-stats-gpu/usage.json
```

The service uses the Linux x86-64 perf ABI. To roll back, disable and stop the service. After six seconds the dashboard falls back to visible per-user DRM clients. Keep the directory in place while CT 116 references it.
