# Docker Critical VM

> [!NOTE]
> #Proxmox #Docker #CloudInit

VM 113 is a full clone of Debian 13 Cloud-Init template 9000 on `pve2`. It hosts Vaultwarden, Anytype and Gitea. Use the host CPU model to expose AVX for MongoDB.

## Guest configuration

| Resource | Configuration |
| --- | --- |
| Compute | 2 vCPUs and 4 GiB RAM |
| Storage | One 64 GiB VirtIO SCSI disk on local thin storage with discard enabled |
| Network | VirtIO on `vmbr0` with a DHCP reservation |
| Administration | SSH as `debian` using a public key and passwordless sudo |
| Recovery | QEMU Guest Agent and daily Proxmox Backup Server backups |

See the [host runbook](../../../../nodes/pve2/deployment.md#guest-startup-order) for startup and addressing.
