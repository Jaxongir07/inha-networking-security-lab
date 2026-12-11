#!/usr/bin/env bash
# Post-quantum TLS demonstration on the lab web server.
#
#   scripts/pq-demo.sh status     show the active TLS profile and what a client negotiates
#   scripts/pq-demo.sh pq         TLS 1.3 only, hybrid X25519MLKEM768 key exchange,
#                                 TLS_AES_256_GCM_SHA384
#   scripts/pq-demo.sh cnsa2      TLS 1.3 only, ML-KEM-1024 key exchange, ML-DSA-87 certificate,
#                                 TLS_AES_256_GCM_SHA384 (creates the ML-DSA-87 CA and
#                                 certificate in shared/pki/pq on first use)
#   scripts/pq-demo.sh standard   back to the default profile (TLS 1.2 + 1.3, EC P-384 certificate)
#
# The change is TEMPORARY: it reconfigures nginx inside the running webserver node. A lab
# restart returns to WEB_TLS_PROFILE from shared/lab.env. Needs a running lab and the
# nodes' OpenSSL 3.5 or newer (ML-KEM and ML-DSA).
#
# This demonstrates post-quantum-capable algorithms that match the CNSA 2.0 targets
# (ML-KEM-1024, ML-DSA-87, AES-256). It is not a compliance certification.
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LAB_DIR="${LAB_DIR:-$ROOT}"
# shellcheck source=../shared/lab.env
. "$ROOT/shared/lab.env"
HOST_NAME="webserver.$LAB_DOMAIN"
CLASSIC_CA=/shared/pki/ca.crt
PQ_CA=/shared/pki/pq/ca-mldsa87.crt

command -v kathara >/dev/null 2>&1 || { echo "kathara is not installed or not in PATH" >&2; exit 2; }

nexec() { kathara exec -d "$LAB_DIR" "$@" 2>&1 | tr -d '\r'; return "${PIPESTATUS[0]}"; }
probe() { # probe CA [GROUPS] -> runs on usermachine, so the traffic crosses firewall and IPS
    local out rc
    out="$(nexec usermachine "/shared/web/tls-probe.sh $HOST_NAME $1 ${2:-}")"; rc=$?
    printf '%s\n' "$out" | sed 's/^/    /'
    return "$rc"
}
expect() { # expect "description" exit-code-wanted -- command...
    local what=$1 want=$2; shift 3
    "$@"; local rc=$?
    if [ "$rc" -eq "$want" ]; then printf '  [ OK ] %s\n' "$what"; else printf '  [FAIL] %s (exit %d, wanted %d)\n' "$what" "$rc" "$want"; FAILED=1; fi
}
FAILED=0

render() { # render PROFILE
    echo "-- switching the web server to profile '$1' (temporary)"
    nexec webserver "/shared/web/render.sh $1" | sed 's/^/    /'
}

case "${1:-status}" in
    status)
        echo "-- active nginx settings"
        nexec webserver "/shared/web/tls-probe.sh --config" | sed 's/^/    /'
        ca=$CLASSIC_CA
        nexec webserver "/shared/web/tls-probe.sh --config" | grep -q 'ML-DSA' && ca=$PQ_CA
        echo "-- client view (usermachine, default OpenSSL groups)"
        probe "$ca"
        ;;
    pq)
        render pq
        echo "-- client offering the hybrid group X25519MLKEM768"
        expect "handshake succeeds with the hybrid group" 0 -- probe "$CLASSIC_CA" X25519MLKEM768
        echo "-- client offering only classical X25519"
        expect "classical-only client is refused" 1 -- probe "$CLASSIC_CA" X25519
        ;;
    cnsa2)
        if ! nexec webserver "test -s /shared/pki/pq/web-mldsa87.crt" >/dev/null; then
            echo "-- creating the ML-DSA-87 CA and server certificate (shared/pki/pq, git-ignored)"
            nexec webserver "/shared/web/pq-cert.sh" | sed 's/^/    /'
        fi
        render cnsa2
        echo "-- client offering ML-KEM-1024 and trusting the ML-DSA-87 CA"
        expect "handshake succeeds with ML-KEM-1024 and an ML-DSA-87 certificate" 0 -- probe "$PQ_CA" MLKEM1024
        echo "-- client offering only classical X25519"
        expect "classical-only client is refused" 1 -- probe "$PQ_CA" X25519
        ;;
    standard)
        render standard
        echo "-- client with default groups"
        expect "handshake succeeds with the default profile" 0 -- probe "$CLASSIC_CA"
        ;;
    *)
        echo "usage: $0 status|pq|cnsa2|standard" >&2
        exit 2
        ;;
esac

[ "$FAILED" -eq 0 ]
