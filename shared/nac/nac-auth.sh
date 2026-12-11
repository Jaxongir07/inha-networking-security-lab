#!/bin/bash
# 802.1X supplicant control for the nacclient node.
#
#   nac-auth.sh start     authenticate (EAP method from NAC_EAP in lab.env), then run DHCP
#   nac-auth.sh status    show supplicant state, address and route
#   nac-auth.sh logoff    send EAPOL-Logoff: the switch closes the port
#   nac-auth.sh logon     authenticate again after a logoff
#   nac-auth.sh stop      stop DHCP client and supplicant
#
# The password is written only into the supplicant's configuration file (0600).
set -u
LAB_NODE=nacclient
. /shared/lib/common.sh

IF=eth0
CONF=/etc/wpa_supplicant/lab-wired.conf
CTRL=/var/run/wpa_supplicant
PIDF=/var/run/wpa_supplicant-lab.pid
DHCP_PIDF=/var/run/udhcpc-lab.pid
LOGF=/var/log/wpa_supplicant.log

wpa_state() { wpa_cli -p "$CTRL" -i "$IF" status 2>/dev/null; }
authorized() { wpa_state | grep -q '^suppPortStatus=Authorized'; }

write_conf() {
    lab_need_secrets nac-user-password
    mkdir -p /etc/wpa_supplicant "$CTRL"
    (
        umask 077
        {
            cat <<WPA
ctrl_interface=$CTRL
ap_scan=0
network={
    key_mgmt=IEEE8021X
    identity="$NAC_USER"
    eapol_flags=0
WPA
            case "$NAC_EAP" in
                md5)
                    printf '    eap=MD5\n'
                    ;;
                ttls-pap)
                    [ -s /shared/pki/ca.crt ] || lab_die "lab CA certificate is missing (scripts/init-secrets.sh)"
                    printf '    eap=TTLS\n    phase2="auth=PAP"\n    anonymous_identity="anonymous@%s"\n' "$LAB_DOMAIN"
                    printf '    ca_cert="/shared/pki/ca.crt"\n    domain_suffix_match="radius.%s"\n' "$LAB_DOMAIN"
                    ;;
                *) lab_die "NAC_EAP must be 'md5' or 'ttls-pap' (found '$NAC_EAP')" ;;
            esac
            printf '    password="'
            tr -d '\n' < /shared/secrets/nac-user-password
            printf '"\n}\n'
        } > "$CONF"
    )
}

stop_dhcp() {
    if [ -s "$DHCP_PIDF" ]; then kill "$(cat "$DHCP_PIDF")" 2>/dev/null; fi
    rm -f "$DHCP_PIDF"
    ip addr flush dev "$IF" 2>/dev/null
}

stop_supplicant() {
    if [ -s "$PIDF" ]; then kill "$(cat "$PIDF")" 2>/dev/null; fi
    rm -f "$PIDF"
    sleep 1
}

run_dhcp() {
    lab_log "requesting a DHCP lease on $IF (VLAN$VLAN_NAC)"
    busybox udhcpc -i "$IF" -p "$DHCP_PIDF" -t 8 -T 3 -S -s /shared/nac/udhcpc.script > /var/log/udhcpc.log 2>&1
    sleep 1
    if ip -4 -o addr show dev "$IF" | grep -q 'inet '; then
        lab_log "address: $(ip -4 -o addr show dev "$IF" | awk '{print $4}' | head -n1), gateway: $(lab_iface_gw "$IF")"
    else
        lab_log "no DHCP lease yet (is the firewall up?). The client keeps retrying: see /var/log/udhcpc.log"
    fi
}

authenticate_once() {
    stop_dhcp
    stop_supplicant
    write_conf
    wpa_supplicant -B -D wired -i "$IF" -c "$CONF" -P "$PIDF" -f "$LOGF" -t || lab_die "wpa_supplicant failed to start"
    lab_log "authenticating with EAP-$NAC_EAP as '$NAC_USER' ..."
    if lab_wait 90 "802.1X authorization" sh -c "wpa_cli -p $CTRL -i $IF status | grep -q '^suppPortStatus=Authorized'"; then
        lab_log "802.1X: port authorized"
        return 0
    fi
    lab_log "802.1X authentication did NOT succeed within 90 s; see $LOGF and the radius node's log"
    return 1
}

# A supplicant that retransmits EAPOL-Start right after a success makes the
# authenticator restart the exchange. If that leaves us without a lease, authenticate
# again (at most three times).
start() {
    ip link set "$IF" up
    for attempt in 1 2 3; do
        authenticate_once || return 1
        run_dhcp
        ip -4 -o addr show dev "$IF" | grep -q 'inet ' && return 0
        lab_log "no lease after authentication (attempt $attempt of 3); authenticating again"
    done
    return 1
}

case "${1:-status}" in
    start) start ;;
    logon) stop_supplicant; start ;;
    logoff)
        stop_dhcp
        wpa_cli -p "$CTRL" -i "$IF" logoff >/dev/null 2>&1
        lab_log "EAPOL-Logoff sent; the switch should close the port"
        ;;
    stop) stop_dhcp; stop_supplicant ;;
    status)
        wpa_state | grep -E '^(wpa_state|suppPortStatus|EAP state|selectedMethod|eap_state|Supplicant PAE state)' || echo "supplicant is not running"
        ip -4 -o addr show dev "$IF"
        ip -4 route show
        ;;
    *) echo "usage: $0 start|status|logon|logoff|stop" >&2; exit 2 ;;
esac
