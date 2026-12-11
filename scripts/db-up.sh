#!/usr/bin/env bash
# Start the MariaDB container (FreeRADIUS backend) and phpMyAdmin on the Docker host.
#   scripts/db-up.sh [--daloradius]
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT/compose"

[ -s "$ROOT/shared/secrets/db-root-password" ] || {
    echo "secrets are missing: run scripts/init-secrets.sh first" >&2; exit 1; }

# shellcheck source=/dev/null
. "$ROOT/shared/lab.env"
export NAC_USER

profiles=()
[ "${1:-}" = "--daloradius" ] && profiles=(--profile daloradius)

docker compose "${profiles[@]}" up -d
echo "waiting for MariaDB ..."
for _ in $(seq 1 60); do
    [ "$(docker inspect -f '{{.State.Health.Status}}' kathara-radius-db 2>/dev/null)" = healthy ] && break
    sleep 2
done
docker compose ps
