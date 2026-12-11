#!/bin/sh
# Read-only TLS 1.3 probe for the post-quantum demo (scripts/pq-demo.sh runs it in the nodes).
#
#   tls-probe.sh HOST CA_FILE [GROUPS]   handshake with HOST:443 and print what was negotiated
#                                        GROUPS limits the key-exchange groups the client offers,
#                                        e.g. X25519MLKEM768, MLKEM1024 or X25519
#   tls-probe.sh --config                (on the web server) show the active nginx TLS settings
#
# Exit status of a handshake probe: 0 = handshake completed and the certificate verified,
# 1 = handshake or verification failed (the reason is printed).
LAB_NODE="$(hostname)"
. /shared/lib/common.sh

if [ "${1:-}" = "--config" ]; then
    grep -E '^[[:space:]]*(ssl_protocols|ssl_ecdh_curve|ssl_conf_command)' /etc/nginx/nginx.conf | sed 's/^[[:space:]]*/nginx: /'
    openssl x509 -in /etc/nginx/tls/server.crt -noout -text 2>/dev/null \
        | sed -n -e 's/^ *Public Key Algorithm: */certificate key: /p' -e 's/^ *Signature Algorithm: */certificate signature: /p' | sort -u
    exit 0
fi

host="${1:?usage: tls-probe.sh HOST CA_FILE [GROUPS]}"
ca="${2:?usage: tls-probe.sh HOST CA_FILE [GROUPS]}"
groups="${3:-}"

[ -r "$ca" ] || lab_die "CA file $ca not found"
if [ -n "$groups" ]; then
    out="$(echo | openssl s_client -connect "$host:443" -servername "$host" -CAfile "$ca" -tls1_3 -groups "$groups" 2>&1)"
else
    out="$(echo | openssl s_client -connect "$host:443" -servername "$host" -CAfile "$ca" -tls1_3 2>&1)"
fi
rc=$?

printf 'client offers : %s\n' "${groups:-OpenSSL defaults}"
if [ "$rc" -ne 0 ] || ! printf '%s\n' "$out" | grep -q 'Verification: OK\|Verify return code: 0'; then
    printf 'result        : FAILED - %s\n' "$(printf '%s\n' "$out" | grep -iE 'alert|error|Verify return code|Verification' | head -n 1 | cut -c1-160)"
    exit 1
fi
field() { printf '%s\n' "$out" | sed -n "$1" | head -n 1; }
printf 'protocol      : %s\n' "$(field 's/^Protocol: *//p')"
printf 'cipher        : %s\n' "$(field 's/^New, [^,]*, Cipher is //p')"
printf 'key exchange  : %s\n' "$(field 's/^Negotiated TLS1.3 group: *//p')"
printf 'server key    : %s\n' "$(field 's/^ *a:PKEY: *//p')"
printf 'signature     : %s\n' "$(field 's/^Peer signature type: *//p')"
printf 'certificate   : verified against %s\n' "$ca"
exit 0
