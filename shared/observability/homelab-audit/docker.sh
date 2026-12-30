# Shared by the interactive and monthly audit collectors.
collect_docker_images() {
  local host suffix
  local -a cmd
  for host in docker-services docker-critical docker-data; do
    suffix="-$host"
    cmd=(sudo -n bash -s)
    if [[ $host == docker-services ]]; then
      suffix=""
      cmd=(bash -s)
    fi
    log "$host Docker images"
    remote "$host" "$SNAP/docker-images$suffix.txt" "${cmd[@]}" <<'EOS' || true
echo "=== docker ps ==="
docker ps --format '{{.Names}} {{.Image}} {{.Status}}' 2>/dev/null | head -n 80
echo "=== Image pin review (running containers) ==="
if ids=$(docker ps -q) && [[ -n "$ids" ]]; then
  if refs=$(docker inspect --type container --format '{{.Name}} {{.Config.Image}}' $ids); then
    while read -r name ref; do
      [[ $ref =~ @sha256:[0-9a-f]{64}$ ]] && continue
      leaf=${ref##*/}
      tag=${leaf##*:}
      if [[ $name == /anytype-sync-logic-netcheck-1 && $ref == ghcr.io/anyproto/any-sync-tools:latest ]]; then
        echo "UPSTREAM $name $ref"
      elif [[ $tag =~ ^[0-9]{6,8}$ && $leaf == *:* ]]; then
        continue
      elif [[ $leaf != *:* || $tag =~ ^(latest|stable|edge|nightly|main|master|dev|beta)(-|$) || $tag =~ ^v?[0-9]+([.][0-9]+)?(-[a-zA-Z].*)?$ ]]; then
        echo "REVIEW $name $ref"
      fi
    done <<< "$refs"
  else
    echo "INCOMPLETE container inspection failed"
  fi
else
  echo "INCOMPLETE no running containers returned or Docker unavailable"
fi
echo "=== secret file modes (no contents) ==="
find /srv -maxdepth 3 \( -name '*.env' -o -name '*.secret' -o -name '*.pwd' \) \
  -printf '%m %u:%g %p\n' 2>/dev/null | head -n 50
EOS
  done
}

collect_docker_bench() {
  local host suffix
  local -a cmd
  for host in docker-services docker-critical docker-data; do
    suffix="-$host"
    cmd=(sudo -n bash -s)
    if [[ $host == docker-services ]]; then
      suffix=""
      cmd=(bash -s)
    fi
    log "$host Docker bench"
    remote "$host" "$SNAP/docker-bench$suffix.txt" "${cmd[@]}" <<'EOS' || true
set -eo pipefail
cd /opt/dev/docker-bench-security
bash docker-bench-security.sh -b | grep -E '\[WARN\]|\[FAIL\]|Score:' | tail -n 120
EOS
  done
}
