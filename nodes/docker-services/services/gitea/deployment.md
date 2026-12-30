# Gitea retirement

The live [Gitea service](../../../docker-critical/services/gitea/deployment.md) runs on VM 113. VM 100 no longer holds a runnable copy. Recover files from backup before attempting rollback. Keep the local backup timer disabled. Before any rollback, stop the VM 113 writer, reconcile the current data and SSH keys, and restore the matching firewall, Caddy and Git SSH routes.
