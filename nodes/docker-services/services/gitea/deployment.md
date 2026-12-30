# Gitea rollback copy

The live [Gitea service](../../../docker-critical/services/gitea/deployment.md) runs on VM 113. VM 100 retains the old files and stopped container with restart disabled. Keep the local backup timer disabled. Before any rollback, stop the VM 113 writer, reconcile the current data and SSH keys, and restore the matching firewall, Caddy and Git SSH routes.
