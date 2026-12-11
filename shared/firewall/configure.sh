#!/bin/ash
# shellcheck shell=dash
# OpenWrt firewall/router configuration for the lab (BusyBox ash, UCI).
# Called by firewall.startup after procd has started netifd, fw4 and dnsmasq.
#
#   eth0  tagged trunk to the IPS/switch; VLAN sub-interfaces eth0.10/.20/.30/.40
#   eth1  Docker bridge ("bridged"): WAN, NAT and published web ports (FW_WAN_IF overrides)
#
# Rewrites /etc/config/{network,firewall,dhcp}. The previous files are kept as
# *.pre-lab the first time this script runs.
set -u
LAB_NODE=firewall
. /shared/lib/common.sh

TRUNK=eth0
FW_DEV_SRV="${FW_DEV_SRV:-}"
FW_DEV_USR="${FW_DEV_USR:-}"
FW_DEV_SEC="${FW_DEV_SEC:-}"
FW_DEV_NAC="${FW_DEV_NAC:-}"
WAN_IF="${FW_WAN_IF:-eth1}"        # Kathara puts the "bridged" interface last

lab_wait 120 "OpenWrt boot (procd init complete)" sh -c 'logread | grep -q "init complete"' \
    || lab_log "WARNING: boot did not report completion; continuing anyway"

# --- WAN: the address Docker gave the bridged interface -----------------------------
ip link set "$TRUNK" up
ip link set "$WAN_IF" up 2>/dev/null
WAN_CIDR="$(ip -4 -o addr show dev "$WAN_IF" | awk '{print $4; exit}')"
WAN_GW="$(ip -4 route show default dev "$WAN_IF" | awk '{print $3; exit}')"
if [ -n "$WAN_CIDR" ] && [ -z "$WAN_GW" ]; then
    WAN_GW="${WAN_CIDR%.*/*}.1"       # Docker bridges put the gateway on .1
fi
lab_log "WAN: ${WAN_CIDR:-none} via ${WAN_GW:-none} on $WAN_IF"

for f in network firewall dhcp; do
    [ -e "/etc/config/$f.pre-lab" ] || cp "/etc/config/$f" "/etc/config/$f.pre-lab" 2>/dev/null
done

# --- /etc/config/network ---------------------------------------------------------------
{
    cat <<NET
config interface 'loopback'
	option device 'lo'
	option proto 'static'
	option ipaddr '127.0.0.1/8'

NET
    # Each VLAN is a tagged sub-interface of the trunk (eth0.10 ...). To attach a VLAN to a
    # dedicated NIC instead, set FW_DEV_SRV / FW_DEV_USR / FW_DEV_SEC / FW_DEV_NAC (for
    # example from lab.conf: firewall[env]="FW_DEV_SRV=eth1"). That is mainly useful when
    # the Docker host has no 802.1Q support.
    for pair in "$VLAN_SRV:$GW_SRV:$FW_DEV_SRV" "$VLAN_USR:$GW_USR:$FW_DEV_USR" \
                "$VLAN_SEC:$GW_SEC:$FW_DEV_SEC" "$VLAN_NAC:$GW_NAC:$FW_DEV_NAC"; do
        vid="${pair%%:*}"
        rest="${pair#*:}"
        gw="${rest%%:*}"
        dev="${rest#*:}"
        if [ -z "$dev" ]; then
            dev="$TRUNK.$vid"
            cat <<NET
config device 'dev$vid'
	option name '$dev'
	option type '8021q'
	option ifname '$TRUNK'
	option vid '$vid'

NET
        fi
        cat <<NET
config interface 'vlan$vid'
	option device '$dev'
	option proto 'static'
	option ipaddr '$gw/24'

NET
    done
    if [ -n "$WAN_CIDR" ]; then
        cat <<NET
config interface 'wan'
	option device '$WAN_IF'
	option proto 'static'
	option ipaddr '$WAN_CIDR'
	option gateway '$WAN_GW'
NET
    fi
} > /etc/config/network

# --- /etc/config/dhcp: DHCP only on VLAN40 (DNS is Technitium on VLAN10) -----------------
start=$DHCP_NAC_START
limit=$((DHCP_NAC_END - DHCP_NAC_START + 1))
cat > /etc/config/dhcp <<DHCP
config dnsmasq
	option domainneeded '1'
	option boguspriv '1'
	option authoritative '1'
	option leasefile '/tmp/dhcp.leases'
	option noresolv '1'
	option port '0'

config dhcp 'vlan$VLAN_NAC'
	option interface 'vlan$VLAN_NAC'
	option dhcpv4 'server'
	option start '$start'
	option limit '$limit'
	option leasetime '$DHCP_LEASE'
	list dhcp_option '6,$IP_DNS'
	list dhcp_option '15,$LAB_DOMAIN'
DHCP

# --- /etc/config/firewall (fw4 / nftables) ------------------------------------------------
{
    cat <<FW
config defaults
	option input 'REJECT'
	option output 'ACCEPT'
	option forward 'REJECT'
	option synflood_protect '1'
	option drop_invalid '1'

FW
    for z in "srv:$VLAN_SRV" "usr:$VLAN_USR" "sec:$VLAN_SEC" "nac:$VLAN_NAC"; do
        zname="${z%%:*}"
        zvlan="${z#*:}"
        cat <<FW
config zone
	option name '$zname'
	list network 'vlan$zvlan'
	option input 'REJECT'
	option output 'ACCEPT'
	option forward 'REJECT'

FW
    done
    cat <<FW
config zone
	option name 'wan'
	list network 'wan'
	option input 'REJECT'
	option output 'ACCEPT'
	option forward 'REJECT'
	option masq '1'
	option mtu_fix '1'

# ---- allowed paths between zones (everything else is rejected) ----
config forwarding
	option src 'usr'
	option dest 'wan'

config forwarding
	option src 'nac'
	option dest 'wan'

# Kali is the lab's attacker: it may reach every internal VLAN, but not the Internet.
config forwarding
	option src 'sec'
	option dest 'srv'

config forwarding
	option src 'sec'
	option dest 'usr'

config forwarding
	option src 'sec'
	option dest 'nac'

FW
    for src in usr nac; do
        cat <<FW
config rule
	option name 'Web-$src-to-webserver'
	option src '$src'
	option dest 'srv'
	option dest_ip '$IP_WEB'
	option proto 'tcp'
	option dest_port '80 443'
	option target 'ACCEPT'

config rule
	option name 'DNS-$src-to-dns'
	option src '$src'
	option dest 'srv'
	option dest_ip '$IP_DNS'
	option proto 'tcp udp'
	option dest_port '53'
	option target 'ACCEPT'

config rule
	option name 'Ping-$src-to-servers'
	option src '$src'
	option dest 'srv'
	option proto 'icmp'
	option icmp_type 'echo-request'
	option family 'ipv4'
	option target 'ACCEPT'

FW
    done
    for z in srv usr sec nac; do
        cat <<FW
config rule
	option name 'Ping-firewall-from-$z'
	option src '$z'
	option proto 'icmp'
	option icmp_type 'echo-request'
	option family 'ipv4'
	option limit '20/second'
	option target 'ACCEPT'

FW
    done
    cat <<FW
config rule
	option name 'DHCP-server-on-nac'
	option src 'nac'
	option proto 'udp'
	option dest_port '67'
	option family 'ipv4'
	option target 'ACCEPT'

# The DNS server forwards names it does not know to public resolvers.
config rule
	option name 'DNS-forwarding-to-internet'
	option src 'srv'
	option dest 'wan'
	option src_ip '$IP_DNS'
	option proto 'tcp udp'
	option dest_port '53'
	option target 'ACCEPT'

# Host ports 8080/8443 -> web server (docker publishes them on the firewall's bridged interface).
config redirect
	option name 'Published-HTTP'
	option src 'wan'
	option src_dport '80'
	option dest 'srv'
	option dest_ip '$IP_WEB'
	option dest_port '80'
	option proto 'tcp'
	option target 'DNAT'

config redirect
	option name 'Published-HTTPS'
	option src 'wan'
	option src_dport '443'
	option dest 'srv'
	option dest_ip '$IP_WEB'
	option dest_port '443'
	option proto 'tcp'
	option target 'DNAT'
FW
} > /etc/config/firewall

# --- apply -----------------------------------------------------------------------------
/etc/init.d/network reload >/dev/null 2>&1
lab_wait 40 "VLAN$VLAN_NAC interface" sh -c "ifstatus vlan$VLAN_NAC 2>/dev/null | grep -q '\"up\": true'" \
    || lab_log "WARNING: vlan$VLAN_NAC is not up (is the kernel's 8021q module available on the Docker host?)"
/etc/init.d/firewall restart >/dev/null 2>&1 || lab_log "WARNING: firewall restart reported an error: run 'fw4 check'"
/etc/init.d/dnsmasq restart >/dev/null 2>&1

lab_log "interfaces: $(ip -4 -o addr show | awk '{printf "%s=%s ", $2, $4}')"
zone_chains="$(nft list table inet fw4 2>/dev/null | grep -cE '^[[:space:]]*chain input_')"
dnsmasq_procs="$(pgrep dnsmasq | wc -l)"
lab_log "$zone_chains of 5 zones loaded in nftables (srv usr sec nac wan); dnsmasq processes: $dnsmasq_procs"
[ "$zone_chains" -eq 5 ] || lab_log "WARNING: expected 5 zones in the fw4 ruleset: run 'fw4 check' and 'nft list table inet fw4'"
[ "$dnsmasq_procs" -ge 1 ] || lab_log "WARNING: dnsmasq is not running, so VLAN$VLAN_NAC clients get no DHCP lease"
