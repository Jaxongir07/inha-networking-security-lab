#!/bin/bash
# Start Open WebUI in Docker (host networking, loopback only), if it is not
# already present. Equivalent to:
#   docker run -d --name open-webui --network host --restart unless-stopped \
#     -e HOST=127.0.0.1 -e PORT=3001 -e OLLAMA_BASE_URL=http://127.0.0.1:11434 \
#     -v open-webui:/app/backend/data ghcr.io/open-webui/open-webui:main
set -euo pipefail
# shellcheck source=env.sh
source "$(dirname "${BASH_SOURCE[0]}")/env.sh"

command -v docker >/dev/null 2>&1 || { echo "ERROR: docker is not installed" >&2; exit 1; }
docker info >/dev/null 2>&1       || { echo "ERROR: docker daemon is not reachable" >&2; exit 1; }

if docker ps -a --format '{{.Names}}' | grep -qx 'open-webui'; then
    if docker ps --format '{{.Names}}' | grep -qx 'open-webui'; then
        echo "open-webui is already running."
    else
        echo "open-webui exists but is stopped; starting it."
        docker start open-webui
    fi
else
    docker run -d \
        --name open-webui \
        --network host \
        --restart unless-stopped \
        -e HOST=127.0.0.1 \
        -e PORT="$WEBUI_PORT" \
        -e OLLAMA_BASE_URL="$OLLAMA_URL" \
        -v open-webui:/app/backend/data \
        "$WEBUI_IMAGE"
fi

echo "Open WebUI: http://127.0.0.1:$WEBUI_PORT  (first start can take a minute)"
