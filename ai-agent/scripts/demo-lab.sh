#!/bin/bash
# Model-independent demonstration that AI Kathara's terminal can inspect and check the lab.
#
# Runs a typical read-only "inspect the lab" session THROUGH the Open Terminal API, the same
# path the chat assistant uses, and prints the real output. Use it as ground truth when you
# compare it with what the model says, or to show that the lab is reachable from the agent.
# Nothing here changes the lab. The API key is read from the key file and sent through a
# header file on stdin; it is never printed.
#
#   ai-agent/scripts/demo-lab.sh            (lab started with `kathara lstart`, Open Terminal running)
#
# Optional environment:  LAB_DIR (the directory the lab was started from, default: the lab root),
#                        SKIP_NODES (passed to scripts/verify-lab.sh), DEMO_WAIT (seconds the
#                        health check may wait for the lab to settle, default 60).
set -euo pipefail
# shellcheck source=env.sh
source "$(dirname "${BASH_SOURCE[0]}")/env.sh"

BASE="http://$OT_HOST:$OT_PORT"
LAB="${LAB_DIR:-.}"
[ -s "$OT_KEY_FILE" ] || { echo "ERROR: API key file missing: $OT_KEY_FILE (run setup-open-terminal.sh)" >&2; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "ERROR: jq is required" >&2; exit 1; }
curl -s -o /dev/null --max-time 5 "$BASE/docs" || { echo "ERROR: Open Terminal is not running on $BASE (start-open-terminal.sh)" >&2; exit 1; }

auth_curl() {   # header comes from stdin so the key never shows in the process list
    printf 'Authorization: Bearer %s\n' "$(cat "$OT_KEY_FILE")" | curl -sS --max-time 40 -H @- "$@"
}

RAN=0; TOTAL=0
run() {   # run "<command>": execute through the API, wait for it, print output and exit code
    local cmd="$1" resp id st n=0
    TOTAL=$((TOTAL + 1))
    printf '\n=== $ %s\n' "$cmd"
    resp=$(auth_curl -X POST "$BASE/execute?wait=20" -H 'Content-Type: application/json' -d "$(jq -cn --arg c "$cmd" '{command:$c}')")
    id=$(jq -r '.id // empty' <<<"$resp")
    st=$(jq -r .status <<<"$resp")
    while [ "$st" = running ] && [ -n "$id" ] && [ "$n" -lt 12 ]; do   # long commands: poll for up to ~4 minutes
        resp=$(auth_curl "$BASE/execute/$id/status?wait=20")
        st=$(jq -r .status <<<"$resp"); n=$((n + 1))
    done
    jq -r '.output[]?.data' <<<"$resp" | tr -d '\r'
    printf -- '--- status=%s exit_code=%s cwd=%s\n' "$st" "$(jq -r .exit_code <<<"$resp")" "$(jq -r .cwd <<<"$resp")"
    if [ "$st" = "done" ]; then RAN=$((RAN + 1)); fi
}

envp=""
[ -n "${LAB_DIR:-}" ] && envp="LAB_DIR=$(printf '%q' "$LAB_DIR") "
[ -n "${SKIP_NODES:-}" ] && envp="${envp}SKIP_NODES=$(printf '%q' "$SKIP_NODES") "

echo "AI Kathara demo: read-only commands executed through the Open Terminal API ($BASE)"
run "pwd"
run "kathara --version"
# `kathara list` draws a live table with a spinner, which is noise without a TTY; docker gives the same facts cleanly
run "docker ps --filter label=app=kathara --format 'table {{.Label \"name\"}}\t{{.Status}}\t{{.Names}}'"
run "${envp}VERIFY_WAIT=${DEMO_WAIT:-60} scripts/verify-lab.sh"
labq="$(printf '%q' "$LAB")"
run "kathara exec -d $labq switch 'ovs-ofctl dump-flows br0'"
run "kathara exec -d $labq nacclient '/shared/nac/nac-auth.sh status'"
run "${envp}scripts/pq-demo.sh status"

echo
echo "$RAN of $TOTAL commands ran through the terminal API."
echo "An exit code other than 0 on verify-lab.sh is a finding about the lab, not a failure of the bridge."
[ "$RAN" -eq "$TOTAL" ]
