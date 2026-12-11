#!/bin/bash
# Configure Technitium DNS Server through its HTTP API: forwarders, recursion
# policy, the lab zone and its records (idempotent). Called by dns.startup.
#
# The admin password is sent from its secret file (curl --data-urlencode name@file)
# and the session token lives in a 0600 temporary file, so neither appears in a
# process list or in the startup trace.
set -u
LAB_NODE=dns
. /shared/lib/common.sh
lab_need_secrets dns-admin-password

API=http://127.0.0.1:5380/api
TOKFILE="$(mktemp)"
trap 'rm -f "$TOKFILE"' EXIT
chmod 600 "$TOKFILE"

lab_wait 90 "Technitium web API" curl -s -m 3 -o /dev/null "$API/user/login" || lab_die "Technitium DNS Server is not answering on port 5380"

curl -sS -m 15 -X POST --data-urlencode user=admin --data-urlencode "pass@/shared/secrets/dns-admin-password" \
    --data-urlencode includeInfo=false "$API/user/login" | jq -r 'select(.status=="ok") | .token' | tr -d '\n' > "$TOKFILE"
[ "$(wc -c < "$TOKFILE")" -gt 20 ] || lab_die "admin login failed (was the admin password changed in the web console?)"

api() { # api ENDPOINT [curl args...] -> prints the JSON status line
    local ep="$1"; shift
    curl -sS -m 20 -X POST --data-urlencode "token@$TOKFILE" "$@" "$API/$ep" | jq -r '"\(.status) \(.errorMessage // "")"'
}

lab_log "settings: forwarders, recursion for private networks only"
api settings/set --data-urlencode forwarders=9.9.9.9,1.1.1.1 --data-urlencode forwarderProtocol=Udp \
    --data-urlencode recursion=AllowOnlyForPrivateNetworks --data-urlencode "dnsServerDomain=dns.$LAB_DOMAIN" >/dev/null

res="$(api zones/create --data-urlencode "zone=$LAB_DOMAIN" --data-urlencode type=Primary)"
case "$res" in ok*) lab_log "zone $LAB_DOMAIN created" ;; *"already exists"*) lab_log "zone $LAB_DOMAIN already exists" ;; *) lab_log "zone create: $res" ;; esac

add_a() { # add_a NAME IP
    res="$(api zones/records/add --data-urlencode "zone=$LAB_DOMAIN" --data-urlencode "domain=$1.$LAB_DOMAIN" \
        --data-urlencode type=A --data-urlencode "ipAddress=$2" --data-urlencode ttl=300 \
        --data-urlencode ptr=true --data-urlencode createPtrZone=true --data-urlencode overwrite=true)"
    case "$res" in ok*) ;; *) lab_log "A $1.$LAB_DOMAIN -> $2: $res" ;; esac
}

add_a firewall    "$GW_SRV"
add_a webserver   "$IP_WEB"
add_a dns         "$IP_DNS"
add_a usermachine "$IP_USER"
add_a kali        "$IP_KALI"
add_a switch      "$IP_SWITCH_RADIUS"
add_a radius      "$IP_RADIUS"

res="$(api zones/records/add --data-urlencode "zone=$LAB_DOMAIN" --data-urlencode "domain=www.$LAB_DOMAIN" \
    --data-urlencode type=CNAME --data-urlencode "cname=webserver.$LAB_DOMAIN" --data-urlencode overwrite=true)"
case "$res" in ok*) ;; *) lab_log "CNAME www: $res" ;; esac

lab_log "DNS ready: $(dig +short @127.0.0.1 "webserver.$LAB_DOMAIN" A 2>/dev/null | head -n1 || true) = webserver.$LAB_DOMAIN"
