#!/bin/bash
# Shared defaults for the AI-agent helper scripts. Source this file; do not run it.
# Every value can be overridden by exporting the variable before running a script.

_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Lab root = directory that contains lab.conf (two levels above ai-agent/scripts).
KATHARA_LAB_DIR="${KATHARA_LAB_DIR:-$(cd "$_SCRIPT_DIR/../.." && pwd)}"

# Where the Python virtual environment with Open Terminal lives.
# (The original notes used both ~/ai-agent-kathara and ~/kathara-ai-agent;
#  one location is used here.)
AGENT_HOME="${AGENT_HOME:-$HOME/ai-agent-kathara}"

# Open Terminal: loopback only, API key stored with 0600 permissions.
OT_HOST="${OT_HOST:-127.0.0.1}"
OT_PORT="${OT_PORT:-8090}"
OT_KEY_DIR="${OT_KEY_DIR:-$HOME/.config/open-terminal}"
OT_KEY_FILE="${OT_KEY_FILE:-$OT_KEY_DIR/api-key}"

# Open WebUI and Ollama.
WEBUI_PORT="${WEBUI_PORT:-3001}"
WEBUI_IMAGE="${WEBUI_IMAGE:-ghcr.io/open-webui/open-webui:main}"
OLLAMA_URL="${OLLAMA_URL:-http://127.0.0.1:11434}"

# Only the Open WebUI origin may call Open Terminal from a browser.
OT_CORS_ORIGINS="${OT_CORS_ORIGINS:-http://127.0.0.1:${WEBUI_PORT},http://localhost:${WEBUI_PORT}}"
