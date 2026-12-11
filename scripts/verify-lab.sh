#!/usr/bin/env bash
# Read-only health check of a RUNNING lab. It changes nothing and reads no secret.
#
#   scripts/verify-lab.sh                      check every node once
#   scripts/verify-lab.sh switch radius        check only the named nodes
#   VERIFY_WAIT=90 scripts/verify-lab.sh       retry a failing node for up to 90 s: after
#                                              `kathara lstart` the lab needs about a minute
#                                              (boot, RADIUS, 802.1X, DHCP) to settle
#   SKIP_NODES="kali evebox" scripts/verify-lab.sh
#   LAB_DIR=/path/to/lab scripts/verify-lab.sh (default: the repository root)
#
# Every node runs shared/lib/selfcheck.sh through `kathara exec`; this script only
# collects and formats the answers. Exit status: 0 when nothing failed.
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LAB_DIR="${LAB_DIR:-$ROOT}"
WAIT="${VERIFY_WAIT:-0}"
SKIP=" ${SKIP_NODES:-} "
# Order: network first, then the services that depend on it.
ALL_NODES=(firewall suricata switch radius dns webserver evebox nacclient usermachine kali)

command -v kathara >/dev/null 2>&1 || { echo "kathara is not installed or not in PATH" >&2; exit 2; }
[ -f "$LAB_DIR/lab.conf" ] || { echo "no lab.conf in $LAB_DIR (set LAB_DIR)" >&2; exit 2; }

NODES=("$@")
[ "${#NODES[@]}" -gt 0 ] || NODES=("${ALL_NODES[@]}")

PASS=0; FAIL=0; SKIPPED=0
say() { # say PASS|FAIL|INFO|SKIP text
    case "$1" in
        PASS) printf '  [ OK ] %s\n' "$2" ;;
        FAIL) printf '  [FAIL] %s\n' "$2" ;;
        INFO) printf '  [info] %s\n' "$2" ;;
        SKIP) printf '  [skip] %s\n' "$2" ;;
    esac
}

run_node() { # run_node NODE -> raw output on stdout, exit code of the self-check
    local out rc
    out="$(kathara exec -d "$LAB_DIR" "$1" "/shared/lib/selfcheck.sh $1" 2>&1)"; rc=$?
    printf '%s\n' "$out" | tr -d '\r'
    return "$rc"
}

for node in "${NODES[@]}"; do
    printf '== %s\n' "$node"
    if [[ "$SKIP" == *" $node "* ]]; then say SKIP "skipped (SKIP_NODES)"; SKIPPED=$((SKIPPED + 1)); continue; fi

    deadline=$((SECONDS + WAIT))
    while :; do
        out="$(run_node "$node")"; rc=$?
        [ "$rc" -eq 0 ] && break
        [ "$SECONDS" -ge "$deadline" ] && break
        sleep 5
    done

    shown=0
    while IFS= read -r line; do
        case "$line" in
            PASS\ *) say PASS "${line#PASS }"; PASS=$((PASS + 1)); shown=1 ;;
            FAIL\ *) say FAIL "${line#FAIL }"; FAIL=$((FAIL + 1)); shown=1 ;;
            INFO\ *) say INFO "${line#INFO }"; shown=1 ;;
        esac
    done <<<"$out"
    if [ "$shown" -eq 0 ]; then
        # Not a self-check answer: Kathara could not run the command (node not running, ...).
        say FAIL "no answer from '$node': $(printf '%s' "$out" | head -n 2 | tr '\n' ' ' | cut -c1-200)"
        FAIL=$((FAIL + 1))
    fi
done

# ---- checks on the host itself -------------------------------------------------------
verdict() { # verdict EXIT_CODE "text if 0" "text if not 0"
    if [ "$1" -eq 0 ]; then say PASS "$2"; PASS=$((PASS + 1)); else say FAIL "$3"; FAIL=$((FAIL + 1)); fi
}
when() { # when "text if true" "text if false" TEST...
    local t=$1 f=$2; shift 2
    if "$@"; then verdict 0 "$t" "$f"; else verdict 1 "$t" "$f"; fi
}
if [ "${#NODES[@]}" -eq "${#ALL_NODES[@]}" ]; then
    printf '== host\n'
    sec="$ROOT/shared/secrets"
    if [ -d "$sec" ]; then
        when "shared/secrets is mode 700" "shared/secrets is mode $(stat -c %a "$sec"), expected 700" [ "$(stat -c %a "$sec")" = 700 ]
        loose="$(find "$sec" "$ROOT/shared/pki" -type f \( -name '*.key' -o -path '*/secrets/*' \) -perm /077 2>/dev/null | head -n 3)"
        when "secret files and private keys are not group/world accessible" "secret files with loose permissions: $(echo "$loose" | tr '\n' ' ')" [ -z "$loose" ]
    else
        verdict 1 "" "shared/secrets does not exist (run scripts/init-secrets.sh)"
    fi
    if command -v curl >/dev/null 2>&1; then
        code="$(curl -s -o /dev/null -m 5 -w '%{http_code}' http://127.0.0.1:8080/ 2>/dev/null)"
        when "published port: http://127.0.0.1:8080/ reaches the web server through the firewall (HTTP 200)" "http://127.0.0.1:8080/ answered '$code' (published by the firewall node)" [ "$code" = 200 ]
        code="$(curl -s -o /dev/null -m 5 -w '%{http_code}' http://127.0.0.1:5636/api/config 2>/dev/null)"
        when "published port: EveBox on 127.0.0.1:5636 asks for a login (HTTP 401)" "EveBox on 127.0.0.1:5636 answered '$code', expected 401" [ "$code" = 401 ]
    fi
fi

printf '\n%d passed, %d failed, %d node(s) skipped\n' "$PASS" "$FAIL" "$SKIPPED"
[ "$FAIL" -eq 0 ]
