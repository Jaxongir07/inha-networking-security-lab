#!/usr/bin/env bash
# Build the lab's container images. Run once before `kathara lstart`.
#
#   scripts/build-images.sh                 # build everything
#   scripts/build-images.sh node openwrt    # build selected images only
#   BASE_IMAGE=ubuntu:26.04 scripts/build-images.sh node   # alternative base for `node`
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TAG="${IMAGE_TAG:-latest}"
ALL=(openwrt node dns kali)
TARGETS=("$@")
[ "${#TARGETS[@]}" -gt 0 ] || TARGETS=("${ALL[@]}")

command -v docker >/dev/null || { echo "docker not found" >&2; exit 1; }

for t in "${TARGETS[@]}"; do
    dir="$ROOT/images/$t"
    [ -f "$dir/Dockerfile" ] || { echo "unknown image '$t' (available: ${ALL[*]})" >&2; exit 1; }
    args=()
    if [ "$t" = node ] && [ -n "${BASE_IMAGE:-}" ]; then
        args+=(--build-arg "BASE_IMAGE=$BASE_IMAGE")
    fi
    echo "==> building ns-lab/$t:$TAG"
    docker build "${args[@]}" -t "ns-lab/$t:$TAG" "$dir"
done
echo "done: $(docker images --format '{{.Repository}}:{{.Tag}}' | grep '^ns-lab/' | tr '\n' ' ')"
