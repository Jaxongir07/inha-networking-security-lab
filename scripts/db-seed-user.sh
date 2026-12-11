#!/usr/bin/env bash
# (Re)create the SQL accounts and the 802.1X test user from shared/secrets.
# scripts/db-up.sh runs this after every start; run it by hand after `scripts/init-secrets.sh --force`.
# It executes inside the container as root (docker exec): the secret files are mode 600, so the
# image's own init hooks, which run as the unprivileged "mysql" user, cannot read them.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=/dev/null
. "$ROOT/shared/lab.env"
docker exec -i -e NAC_USER="$NAC_USER" kathara-radius-db sh /seed-users.sh
