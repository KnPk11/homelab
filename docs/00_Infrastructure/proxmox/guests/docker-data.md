# Docker Data VM

> [!NOTE]
> #Proxmox #Docker #CloudInit

VM 114 runs on `pve2` as a full clone of Debian 13 Cloud-Init template 9000. It hosts Airflow, Kafka, dbt and Spark under Portainer.

| Resource | Configuration |
| --- | --- |
| Compute | 4 host vCPUs and 6 GiB RAM |
| Storage | One 64 GiB VirtIO SCSI disk on local thin storage with discard enabled |
| Network | VirtIO on `vmbr0` with a DHCP reservation and guest firewall |
| Startup | Order 4, after VM 113 |
| Backup | Daily PBS job at 04:20 |

Preserve the PostgreSQL 16 and task log volumes with the application credentials. See the [node runbook](../../../../nodes/docker-data/deployment.md) before recovery.
