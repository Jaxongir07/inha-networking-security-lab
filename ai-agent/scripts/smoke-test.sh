#!/bin/bash
# Model-independent smoke test of the Open Terminal API. Runs the same three
# commands as the chat prompts (pwd, whoami, cat /etc/os-release) and prints the
# real output, so the model's answers can be compared with ground truth.
# The API key is read from the key file and sent via a header file on stdin;
# it is never printed and never appears in the process list.
set -euo pipefail
# shellcheck source=env.sh
source "$(dirname "${BASH_SOURCE[0]}")/env.sh"

BASE="http://$OT_HOST:$OT_PORT"
[ -s "$OT_KEY_FILE" ] || { echo "ERROR: API key file missing: $OT_KEY_FILE" >&2; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "ERROR: jq is required" >&2; exit 1; }

FAIL=0
pass() { printf '[PASS] %s\n' "$*"; }
fail() { printf '[FAIL] %s\n' "$*"; FAIL=1; }

auth_curl() {   # auth_curl <curl args...>; header comes from stdin
    printf 'Authorization: Bearer %s\n' "$(cat "$OT_KEY_FILE")" | curl -sS --max-time 30 -H @- "$@"
}

echo "== API availability =="
code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "$BASE/docs" || true)
if [ "$code" = "200" ]; then
    pass "GET /docs -> 200"
else
    fail "GET /docs -> $code (is Open Terminal running?)"
    exit 1
fi

code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 -X POST "$BASE/execute" \
        -H 'Content-Type: application/json' -d '{"command":"true"}' || true)
if [ "$code" = "401" ]; then
    pass "POST /execute without key -> 401 (authentication enforced)"
else
    fail "POST /execute without key -> $code (expected 401)"
fi

echo
echo "== Command execution =="
run() {
    local cmd="$1" resp
    resp=$(auth_curl -X POST "$BASE/execute?wait=20" -H 'Content-Type: application/json' \
            -d "$(jq -cn --arg c "$cmd" '{command:$c}')")
    echo "--- \$ $cmd"
    echo "status=$(jq -r .status <<<"$resp") exit_code=$(jq -r .exit_code <<<"$resp") cwd=$(jq -r .cwd <<<"$resp")"
    jq -r '.output[]?.data' <<<"$resp" | tr -d '\r'
    if [ "$(jq -r .status <<<"$resp")" = "done" ] && [ "$(jq -r .exit_code <<<"$resp")" = "0" ]; then
        pass "$cmd"
    else
        fail "$cmd"
    fi
    LAST_CWD=$(jq -r .cwd <<<"$resp")
}

run "pwd"
if [ "$(readlink -f "$LAST_CWD")" = "$(readlink -f "$KATHARA_LAB_DIR")" ]; then
    pass "working directory is the Kathara lab root"
else
    fail "working directory is $LAST_CWD, expected $KATHARA_LAB_DIR"
fi
run "whoami"
run "cat /etc/os-release"

echo
[ "$FAIL" -eq 0 ] && echo "Smoke test passed." || echo "Smoke test FAILED."
exit "$FAIL"
