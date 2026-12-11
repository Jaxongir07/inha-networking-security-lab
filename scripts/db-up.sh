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
healthy=no
for _ in $(seq 1 60); do
    if [ "$(docker inspect -f '{{.State.Health.Status}}' kathara-radius-db 2>/dev/null)" = healthy ]; then healthy=yes; break; fi
    sleep 2
done
[ "$healthy" = yes ] || { echo "MariaDB did not become healthy; see: docker logs kathara-radius-db" >&2; exit 1; }

# Accounts and the test user are created as root through `docker exec`: the image's init hooks run as the
# unprivileged "mysql" user, which cannot read the secret files (mode 600). Idempotent.
"$ROOT/scripts/db-seed-user.sh"
docker compose ps
