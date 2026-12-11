#!/bin/bash
# Read-only prerequisite check: Ollama, Kathara, Docker.
#   ollama list
#   kathara --version
#   curl http://127.0.0.1:11434/api/tags
# Exit status is non-zero if any check fails.
set -u
# shellcheck source=env.sh
source "$(dirname "${BASH_SOURCE[0]}")/env.sh"

FAIL=0
ok()   { printf '[ OK ] %s\n' "$*"; }
bad()  { printf '[FAIL] %s\n' "$*"; FAIL=1; }

echo "== Ollama models (ollama list) =="
if command -v ollama >/dev/null 2>&1; then
    if ollama list; then ok "ollama CLI works"; else bad "ollama list failed"; fi
else
    bad "ollama is not installed or not in PATH"
fi

echo
echo "== Ollama API ($OLLAMA_URL/api/tags) =="
if command -v curl >/dev/null 2>&1; then
    if body=$(curl -fsS --max-time 5 "$OLLAMA_URL/api/tags" 2>&1); then
        if command -v jq >/dev/null 2>&1; then
            printf '%s\n' "$body" | jq -r '.models[].name' | sed 's/^/  model: /'
        fi
        ok "Ollama API reachable"
    else
        bad "Ollama API not reachable: $body"
    fi
else
    bad "curl is not installed"
fi

echo
echo "== Kathara (kathara --version) =="
if command -v kathara >/dev/null 2>&1; then
    if kathara --version; then ok "kathara CLI works"; else bad "kathara --version failed"; fi
else
    bad "kathara is not installed or not in PATH"
fi

echo
echo "== Docker Engine =="
if command -v docker >/dev/null 2>&1; then
    if dv=$(docker version --format '{{.Server.Version}}' 2>/dev/null) && [ -n "$dv" ]; then
        echo "docker server version: $dv"
        ok "docker daemon reachable"
    else
        bad "docker CLI present but daemon is not reachable (permissions or service stopped)"
    fi
else
    bad "docker is not installed or not in PATH"
fi

echo
echo "== Lab directory =="
if [ -f "$KATHARA_LAB_DIR/lab.conf" ]; then
    ok "lab.conf found in $KATHARA_LAB_DIR"
else
    bad "lab.conf not found in $KATHARA_LAB_DIR (set KATHARA_LAB_DIR)"
fi

exit "$FAIL"
