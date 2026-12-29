# Docker Data VM

> [!NOTE]
> #Proxmox #Docker #CloudInit

VM 114 runs on `pve2` as a full clone of Debian 13 Cloud-Init template 9000. It preserves the dormant Airflow and dbt environment. Only the Portainer agent runs in Docker.

| Resource | Configuration |
| --- | --- |
| Compute | 4 host vCPUs and 8 GiB RAM |
| Storage | One 64 GiB VirtIO SCSI disk on local thin storage with discard enabled |
| Network | VirtIO on `vmbr0` with a DHCP reservation and guest firewall |
| Startup | Order 4, after VM 113 |
| Backup | Daily PBS job at 04:20 |

Preserve the detached PostgreSQL volume alongside the application files. See the [node runbook](../../../../nodes/docker-data/deployment.md) before recovery.
