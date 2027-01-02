# Command Centre and local web applications

> [!NOTE]
> #Dashboard #Systemd #PBS

Restore VM 103 from pbs-linux for a full recovery. Runtime data lives under /opt/dev/web-apps and /opt/dev/web-apps-private, with service definitions in /etc/systemd/system. Retain runtime-only secrets, /etc/soundboard.env and the StoryCards database. Keep the application user labapps separate from k. The local-user.conf overrides set User and Group to labapps and NoNewPrivileges=true for the web applications.

Command Centre runs as k on port 8088 behind Caddy SSO. Keep linger enabled for k and XDG_RUNTIME_DIR=/run/user/1000 in the service. Hermes controls both hermes-gateway and hermes-dashboard. OpenClaw controls openclaw-gateway. These switches operate through systemctl --user. Restore services.json as root:k mode 0640 under homelab-dashboard. Run [configure-catalog.py](configure-catalog.py) against the original catalogue to replace the media and stats cards.

Install [homelab-dashboard-power](homelab-dashboard-power) root-owned mode 0755 in /usr/local/bin. Allow k to run only this helper in the dashboard sudoers entry and validate with visudo. The fixed list covers the remaining 14 apps including the two StoryCards background workers. The migrated active set was StoryCards and both workers, Night-Time, NVIDIA Model Benchmark, Edenfans and Soundboard. Leave the other apps disabled until selected.

Check /api/overview, the 16 service cards and the local user manager. Update Caddy including the runtime experimental routes for ports 5000, 10521, 10639 and 10742. For rollback stop the destination workers before transferring current SQLite data, restore source units, then restore routing. Avoid duplicate writers.
