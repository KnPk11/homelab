# Canonical checkout on the remote node. Physical hosts use the original layout.
repo_path_for_node() {
    case "$1" in
        pve1|pve2|scratch-pc) echo /opt/homelab-repo ;;
        *) echo /opt/dev/homelab_repo ;;
    esac
}
