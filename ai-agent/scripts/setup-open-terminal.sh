#!/bin/bash
# One-time (idempotent) setup of Open Terminal for the Kathara AI agent.
#   1. install OS packages          (skip with SKIP_APT=1)
#   2. create the working directory and a Python virtual environment
#   3. pip install open-terminal and verify it runs
#   4. create a random API key with 0600 permissions (never printed)
set -euo pipefail
# shellcheck source=env.sh
source "$(dirname "${BASH_SOURCE[0]}")/env.sh"

SUDO=""
if [ "$(id -u)" -ne 0 ]; then SUDO="sudo"; fi

echo "== 1/4 OS packages =="
if [ "${SKIP_APT:-0}" = "1" ]; then
    echo "SKIP_APT=1 -> skipping apt"
else
    $SUDO apt update
    $SUDO apt install -y python3-venv python3-pip openssl curl jq
fi
for tool in python3 openssl curl jq; do
    command -v "$tool" >/dev/null 2>&1 || { echo "ERROR: $tool is required but missing" >&2; exit 1; }
done

echo "== 2/4 Working directory and virtual environment: $AGENT_HOME =="
mkdir -p "$AGENT_HOME"
if [ ! -x "$AGENT_HOME/venv/bin/python" ]; then
    python3 -m venv "$AGENT_HOME/venv"
fi

echo "== 3/4 Open Terminal =="
"$AGENT_HOME/venv/bin/pip" install --quiet open-terminal
"$AGENT_HOME/venv/bin/open-terminal" --version
"$AGENT_HOME/venv/bin/open-terminal" run --help >/dev/null

echo "== 4/4 API key =="
mkdir -p "$OT_KEY_DIR"
chmod 700 "$OT_KEY_DIR"
if [ ! -s "$OT_KEY_FILE" ]; then
    ( umask 077; openssl rand -hex 32 > "$OT_KEY_FILE" )
    echo "API key generated: $OT_KEY_FILE"
else
    echo "API key already exists: $OT_KEY_FILE (kept)"
fi
chmod 600 "$OT_KEY_FILE"
echo "Key permissions: $(stat -c '%a' "$OT_KEY_FILE") (expected 600). The key is not printed."

echo
echo "Setup finished. Next: ai-agent/scripts/start-open-terminal.sh"
