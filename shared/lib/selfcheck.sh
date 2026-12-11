#!/bin/sh
# Read-only health check that runs INSIDE one lab node.
#
#   /shared/lib/selfcheck.sh <node>        (normally started by scripts/verify-lab.sh)
#
# One line per check:  PASS|FAIL|INFO <description>[: detail]
# Exit status: 0 when nothing failed, 1 otherwise. Nothing is changed, no secret is read.
# POSIX sh: the same file runs on Debian (dash/bash) and on OpenWrt (BusyBox ash).
NODE="${1:-$(hostname)}"
LAB_NODE="$NODE"
. /shared/lib/common.sh

FAILS=0
pass() { printf 'PASS %s\n' "$*"; }
fail() { printf 'FAIL %s\n' "$*"; FAILS=$((FAILS + 1)); }
info() { printf 'INFO %s\n' "$*"; }
# outcome EXIT_CODE "text when 0" "text when not 0": records PASS or FAIL
outcome() { if [ "$1" -eq 0 ]; then pass "$2"; else fail "$3"; fi; }
# when "text if true" "text if false" TEST...   e.g.  when "ok" "bad" [ "$n" -ge 1 ]
when() { _wt=$1; _wf=$2; shift 2; if "$@"; then pass "$_wt"; else fail "$_wf"; fi; }
# check "description" command [args...]
check() {
    _d=$1; shift
    if "$@" >/dev/null 2>&1; then pass "$_d"; else fail "$_d"; fi
}
http_code() { curl -s -o /dev/null -m 5 -w '%{http_code}' "$@" 2>/dev/null; }
has_addr() { ip -4 -o addr show 2>/dev/null | awk '{print $4}' | grep -qx "$1"; }
# Names of the lab zone resolve through the lab DNS server (Technitium).
check_dns() {
    _a="$(dig +short +time=2 +tries=1 "@$IP_DNS" "webserver.$LAB_DOMAIN" A 2>/dev/null | head -n 1)"
    if [ "$_a" = "$IP_WEB" ]; then pass "DNS: webserver.$LAB_DOMAIN -> $IP_WEB via $IP_DNS"; else fail "DNS: webserver.$LAB_DOMAIN via $IP_DNS returned '${_a:-nothing}', expected $IP_WEB"; fi
}
check_web() {
    when "HTTP: http://webserver.$LAB_DOMAIN/ answers 200" "HTTP: http://webserver.$LAB_DOMAIN/ did not answer 200" [ "$(http_code "http://webserver.$LAB_DOMAIN/")" = 200 ]
    when "HTTPS: certificate verifies against the lab CA and the page answers 200" "HTTPS: https://webserver.$LAB_DOMAIN/ failed (certificate, name or TLS profile)" [ "$(http_code --cacert /shared/pki/ca.crt "https://webserver.$LAB_DOMAIN/")" = 200 ]
}

node_firewall() {
    _z="$(nft list table inet fw4 2>/dev/null | grep -cE '^[[:space:]]*chain input_')"
    when "fw4: 5 zones loaded (srv usr sec nac wan)" "fw4: $_z of 5 zones loaded (run 'fw4 check')" [ "$_z" -eq 5 ]
    for _g in "$GW_SRV" "$GW_USR" "$GW_SEC" "$GW_NAC"; do
        has_addr "$_g/24"; outcome $? "VLAN gateway $_g/24 is configured" "VLAN gateway $_g/24 is missing (802.1Q support on the Docker host?)"
    done
    check "dnsmasq (DHCP for VLAN$VLAN_NAC) is running" pgrep dnsmasq
    nft list table inet fw4 2>/dev/null | grep -q masquerade; outcome $? "NAT: masquerade on the WAN zone" "NAT: no masquerade rule"
    nft list table inet fw4 2>/dev/null | grep -q "dnat ip to $IP_WEB:80"; outcome $? "port forward: WAN :80 -> $IP_WEB:80" "port forward to the web server is missing"
    info "WAN: $(ip -4 -o addr show 2>/dev/null | awk '$4 !~ /^10\.34\./ && $2 != "lo" {printf "%s=%s ", $2, $4}')"
}

node_suricata() {
    _pf=/var/run/suricata/suricata.pid
    if [ -s "$_pf" ] && kill -0 "$(cat "$_pf")" 2>/dev/null; then pass "Suricata is running"; else fail "Suricata is not running"; fi
    grep -q 'copy-mode: ips' /shared/suricata/suricata.yaml; outcome $? "inline IPS mode (copy-mode: ips)" "suricata.yaml is not in IPS mode"
    check "command socket answers (suricatasc)" suricatasc -c uptime
    info "rules in lab.rules: $(grep -c '^\(alert\|drop\)' /shared/suricata/rules/lab.rules)"
    if [ -f /shared/logs/suricata/eve.json ]; then
        info "eve.json: $(wc -l < /shared/logs/suricata/eve.json) events, $(grep -c '"event_type":"alert"' /shared/logs/suricata/eve.json) alerts"
    else
        fail "eve.json does not exist"
    fi
}

node_switch() {
    check "Open vSwitch bridge $BR exists" ovs-vsctl br-exists "$BR"
    when "fail-mode is secure (without flows nothing is forwarded)" "fail-mode of $BR is not 'secure'" [ "$(ovs-vsctl get-fail-mode "$BR" 2>/dev/null)" = secure ]
    _n="$(ovs-ofctl dump-flows "$BR" 2>/dev/null | grep -c 'cookie=0x4e410000')"
    when "base OpenFlow flows installed ($_n)" "no base flows (cookie 0x4e410000) on $BR" [ "$_n" -ge 1 ]
    check "hostapd (802.1X authenticator) is running" pgrep -x hostapd
    info "datapath: $(ovs-vsctl get bridge "$BR" datapath_type 2>/dev/null | tr -d '"' | sed 's/^$/system (kernel)/'), ports: $(ovs-vsctl list-ports "$BR" 2>/dev/null | tr '\n' ' ')"
    info "802.1X-authorized clients (per-MAC flows): $(ovs-ofctl dump-flows "$BR" 2>/dev/null | grep -c 'cookie=0x4e410001')"
}

node_radius() {
    check "FreeRADIUS is running" pgrep -x freeradius
    _h="${DB_HOST:-$(lab_iface_gw eth1)}"; [ -n "$_h" ] || _h=172.17.0.1
    nc -z -w 2 "$_h" "$DB_PORT" >/dev/null 2>&1; outcome $? "SQL backend reachable at $_h:$DB_PORT" "SQL backend $_h:$DB_PORT is not reachable (run scripts/db-up.sh on the host)"
    _l="$(grep -E 'Login (OK|incorrect)' /var/log/freeradius/radius.log 2>/dev/null | tail -n 1 | cut -c1-160)"
    info "last authentication: ${_l:-none yet}"
}

node_nacclient() {
    _s="$(wpa_cli -p /var/run/wpa_supplicant -i eth0 status 2>/dev/null)"
    printf '%s\n' "$_s" | grep -q '^suppPortStatus=Authorized'; outcome $? "802.1X: port is authorized" "802.1X: port is NOT authorized (see /var/log/wpa_supplicant.log)"
    info "EAP method: $(printf '%s\n' "$_s" | sed -n 's/^selectedMethod=//p' | head -n 1)"
    ip -4 -o addr show dev eth0 2>/dev/null | grep -q " ${GW_NAC%.*}\."; outcome $? "DHCP: address from VLAN$VLAN_NAC ($(ip -4 -o addr show dev eth0 | awk '{print $4; exit}'))" "DHCP: no VLAN$VLAN_NAC address on eth0"
    when "default gateway is $GW_NAC" "default gateway is not $GW_NAC" [ "$(lab_iface_gw eth0)" = "$GW_NAC" ]
    check_dns
    check_web
}

node_webserver() {
    check "nginx is running" pgrep -x nginx
    when "serves the visit card on :80" "nothing answers 200 on :80" [ "$(http_code http://127.0.0.1/)" = 200 ]
    when "serves HTTPS on :443 with a certificate from the lab CA" "HTTPS on :443 failed" [ "$(http_code --cacert /shared/pki/ca.crt --resolve "webserver.$LAB_DOMAIN:443:127.0.0.1" "https://webserver.$LAB_DOMAIN/")" = 200 ]
    _o="$(echo | openssl s_client -connect 127.0.0.1:443 -servername "webserver.$LAB_DOMAIN" -CAfile /shared/pki/ca.crt 2>/dev/null)"
    _v() { printf '%s\n' "$_o" | sed -n "$1" | head -n 1; }
    info "TLS now: $(_v 's/^Protocol: *//p'), $(_v 's/^New, [^,]*, Cipher is //p'), key exchange $(_v 's/^Negotiated TLS1.3 group: *//p') (default profile in lab.env: $WEB_TLS_PROFILE)"
}

node_dns() {
    ss -lun 2>/dev/null | awk '{print $4}' | grep -q ':53$'; outcome $? "DNS server listens on UDP 53" "nothing listens on UDP 53"
    if ss -ltn 2>/dev/null | awk '{print $4}' | grep -q ':5380$'; then info "web console on :5380 (reachable only inside the lab)"; else info "web console on :5380 is not listening"; fi
}

node_usermachine() {
    ping -c 1 -W 2 "$GW_USR" >/dev/null 2>&1; outcome $? "gateway $GW_USR answers ping" "gateway $GW_USR does not answer ping"
    check_dns
    check_web
    _p="$(dig +short +time=2 +tries=1 "@$IP_DNS" -x "$IP_WEB" 2>/dev/null | head -n 1)"
    when "DNS: reverse lookup of $IP_WEB is webserver.$LAB_DOMAIN" "DNS: reverse lookup of $IP_WEB returned '${_p:-nothing}'" [ "$_p" = "webserver.$LAB_DOMAIN." ]
    ! { ping -c 1 -W 2 "$IP_KALI" >/dev/null 2>&1; }; outcome $? "policy: VLAN$VLAN_USR cannot reach the security zone (VLAN$VLAN_SEC)" "policy: VLAN$VLAN_USR can reach the security zone $IP_KALI (should be blocked)"
}

node_kali() {
    ping -c 1 -W 2 "$GW_SEC" >/dev/null 2>&1; outcome $? "gateway $GW_SEC answers ping" "gateway $GW_SEC does not answer ping"
    check_dns
    check_web
    ping -c 1 -W 2 "$IP_USER" >/dev/null 2>&1; outcome $? "policy: security zone can reach VLAN$VLAN_USR" "policy: security zone cannot reach $IP_USER"
}

node_evebox() {
    check "EveBox is running" pgrep -x evebox
    _c="$(http_code http://127.0.0.1:5636/api/config)"
    case "$_c" in
        401) pass "web UI requires a login (HTTP 401 without credentials)" ;;
        200) fail "web UI answers WITHOUT authentication" ;;
        *)   fail "web UI answered HTTP '$_c' on :5636" ;;
    esac
}

BR=br0
case "$NODE" in
    firewall|suricata|switch|radius|nacclient|webserver|dns|usermachine|kali|evebox) "node_$NODE" ;;
    *) echo "FAIL unknown node '$NODE'"; exit 2 ;;
esac
[ "$FAILS" -eq 0 ]
