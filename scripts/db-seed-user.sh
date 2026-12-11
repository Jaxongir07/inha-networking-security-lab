#!/usr/bin/env bash
# (Re)create the SQL accounts and the 802.1X test user from shared/secrets.
# Use after running `scripts/init-secrets.sh --force`; the database initialisation
# script only runs when the data volume is created.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=/dev/null
. "$ROOT/shared/lab.env"
docker exec -i -e NAC_USER="$NAC_USER" kathara-radius-db sh /docker-entrypoint-initdb.d/20-users.sh
