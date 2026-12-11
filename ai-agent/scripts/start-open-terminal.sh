#!/bin/bash
# Start Open Terminal in the foreground, bound to loopback, with its working
# directory set to the Kathara lab root.
#
# The API key is passed through the OPEN_TERMINAL_API_KEY environment variable
# (supported by `open-terminal run`) instead of --api-key, so it does not appear
# in the process list.
set -euo pipefail
# shellcheck source=env.sh
source "$(dirname "${BASH_SOURCE[0]}")/env.sh"

OT_BIN="$AGENT_HOME/venv/bin/open-terminal"

[ -x "$OT_BIN" ]                 || { echo "ERROR: $OT_BIN not found. Run setup-open-terminal.sh first." >&2; exit 1; }
[ -s "$OT_KEY_FILE" ]            || { echo "ERROR: API key file missing or empty: $OT_KEY_FILE" >&2; exit 1; }
[ -f "$KATHARA_LAB_DIR/lab.conf" ] || { echo "ERROR: $KATHARA_LAB_DIR is not a Kathara lab (lab.conf missing). Set KATHARA_LAB_DIR." >&2; exit 1; }

# Refuse a key file that other users can read.
if [ -n "$(find "$OT_KEY_FILE" -perm /077 2>/dev/null)" ]; then
    echo "ERROR: $OT_KEY_FILE is accessible by group/others. Run: chmod 600 \"$OT_KEY_FILE\"" >&2
    exit 1
fi

# Do not start a second instance on the same port.
if (exec 3<>"/dev/tcp/$OT_HOST/$OT_PORT") 2>/dev/null; then
    echo "ERROR: something is already listening on $OT_HOST:$OT_PORT" >&2
    exit 1
fi

OPEN_TERMINAL_API_KEY="$(cat "$OT_KEY_FILE")"
export OPEN_TERMINAL_API_KEY

echo "Starting Open Terminal"
echo "  listen : http://$OT_HOST:$OT_PORT   (API docs: http://$OT_HOST:$OT_PORT/docs)"
echo "  cwd    : $KATHARA_LAB_DIR"
echo "  CORS   : $OT_CORS_ORIGINS"
echo "Commands run with the permissions of user '$(id -un)'. Press Ctrl+C to stop."

exec "$OT_BIN" run \
    --host "$OT_HOST" \
    --port "$OT_PORT" \
    --cwd "$KATHARA_LAB_DIR" \
    --cors-allowed-origins "$OT_CORS_ORIGINS"
