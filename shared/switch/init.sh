#!/bin/bash
# Switch bring-up: interfaces, Open vSwitch, the 802.1X port and hostapd.
# Called by switch.startup. The RADIUS shared secret is only written into
# hostapd's configuration file (mode 0600); it never appears in a command line.
set -u
LAB_NODE=switch
. /shared/lib/common.sh
lab_need_secrets radius-shared-secret

BR=br0
NAC_BR=br-nac            # Linux bridge: EAPOL stays visible to hostapd on the port
NAC_VETH_L=nac-br        # veth end inside br-nac
NAC_VETH_O=nac-ovs       # veth end that is the Open vSwitch port (VLAN40)
lab_logdir switch >/dev/null     # create /shared/logs/switch for nac.log

for i in eth0 eth1 eth2 eth3 eth4 eth5 eth6; do
    ip link set "$i" up
done
ip addr replace "$IP_SWITCH_RADIUS/24" dev eth6

# --- Open vSwitch daemons ----------------------------------------------------------
mkdir -p /var/run/openvswitch /var/log/openvswitch /etc/openvswitch
if ! /usr/share/openvswitch/scripts/ovs-ctl --system-id=random --no-mlockall status >/dev/null 2>&1; then
    /usr/share/openvswitch/scripts/ovs-ctl --system-id=random --no-mlockall start \
        > /var/log/ovs-ctl.log 2>&1 || { tail -n 20 /var/log/ovs-ctl.log; lab_die "ovs-ctl start failed"; }
fi
lab_wait 30 "ovsdb" ovs-vsctl --timeout=5 show || lab_die "Open vSwitch database is not responding"

case "$OVS_DATAPATH" in
    system|netdev) DP="$OVS_DATAPATH" ;;
    auto|"")
        if [ -d /sys/module/openvswitch ] || modprobe openvswitch 2>/dev/null; then DP=system; else DP=netdev; fi ;;
    *) lab_die "OVS_DATAPATH must be auto, system or netdev (found '$OVS_DATAPATH')" ;;
esac
lab_log "Open vSwitch datapath: $DP$([ "$DP" = netdev ] && echo ' (userspace; kernel module not available)')"

# The userspace datapath implements the bridge's local port as a TAP device.
if [ "$DP" = netdev ] && [ ! -c /dev/net/tun ]; then
    mkdir -p /dev/net && mknod /dev/net/tun c 10 200 2>/dev/null && chmod 666 /dev/net/tun
fi

ovs-vsctl --may-exist add-br "$BR" -- set bridge "$BR" datapath_type="$DP" fail_mode=secure
if ! lab_wait 20 "bridge $BR in the $DP datapath" sh -c "ovs-appctl dpif/show 2>/dev/null | grep -q '^[[:space:]]*$BR'"; then
    grep -E 'ERR|WARN' /var/log/openvswitch/ovs-vswitchd.log | tail -n 5
    lab_die "Open vSwitch could not create $BR in the $DP datapath. Load the host's openvswitch kernel module (sudo modprobe openvswitch) or make /dev/net/tun available to the container."
fi

# --- VLAN ports -----------------------------------------------------------------------
ovs-vsctl --may-exist add-port "$BR" eth0 -- set port eth0 vlan_mode=trunk trunks="$VLAN_SRV,$VLAN_USR,$VLAN_SEC,$VLAN_NAC"
ovs-vsctl --may-exist add-port "$BR" eth1 tag="$VLAN_SRV"     # webserver
ovs-vsctl --may-exist add-port "$BR" eth2 tag="$VLAN_SRV"     # dns
ovs-vsctl --may-exist add-port "$BR" eth3 tag="$VLAN_USR"     # usermachine
ovs-vsctl --may-exist add-port "$BR" eth4 tag="$VLAN_SEC"     # kali

# --- 802.1X controlled port ----------------------------------------------------------
# hostapd needs to see EAPOL frames on the physical port. A port owned by Open
# vSwitch's kernel datapath would swallow them, so the port sits in a small Linux
# bridge (which passes the link-local EAPOL group address up to hostapd) and a veth
# pair connects that bridge to Open vSwitch as an access port in VLAN40.
ip link show "$NAC_BR" >/dev/null 2>&1 || {
    ip link add "$NAC_BR" type bridge
    ip link add "$NAC_VETH_L" type veth peer name "$NAC_VETH_O"
    ip link set "$NAC_VETH_L" master "$NAC_BR"
    ip link set "$NAC_PORT_IFACE" master "$NAC_BR"
}
for i in "$NAC_PORT_IFACE" "$NAC_VETH_L" "$NAC_VETH_O" "$NAC_BR"; do ip link set "$i" up; done
ovs-vsctl --may-exist add-port "$BR" "$NAC_VETH_O" tag="$VLAN_NAC"

# --- default flows: normal switching, but the 802.1X port starts closed -----------------
# cookie 0x4e41 ("NA") marks every flow that belongs to the lab's NAC logic.
ovs-ofctl del-flows "$BR"
ovs-ofctl add-flow "$BR" "cookie=0x4e410000,priority=0,actions=drop"
ovs-ofctl add-flow "$BR" "cookie=0x4e410000,priority=100,actions=NORMAL"
ovs-ofctl add-flow "$BR" "cookie=0x4e410000,priority=200,in_port=$NAC_VETH_O,actions=drop"
ovs-ofctl mod-port "$BR" "$NAC_VETH_O" no-flood
lab_log "port $NAC_PORT_IFACE is closed until a supplicant authenticates"

# --- hostapd (wired IEEE 802.1X authenticator) -----------------------------------------
mkdir -p /var/run/hostapd /etc/hostapd
(
    umask 077
    {
        cat <<HAPD
interface=$NAC_PORT_IFACE
driver=wired
ctrl_interface=/var/run/hostapd
ieee8021x=1
eap_reauth_period=3600
use_pae_group_addr=1
own_ip_addr=$IP_SWITCH_RADIUS
nas_identifier=switch.$LAB_DOMAIN
auth_server_addr=$IP_RADIUS
auth_server_port=1812
HAPD
        printf 'auth_server_shared_secret='
        cat /shared/secrets/radius-shared-secret
        printf '\n'
    } > /etc/hostapd/lab-wired.conf
)

pkill -x hostapd 2>/dev/null; pkill -x hostapd_cli 2>/dev/null
hostapd -B -t -P /var/run/hostapd-lab.pid -f /var/log/hostapd.log /etc/hostapd/lab-wired.conf \
    || lab_die "hostapd failed to start (see /var/log/hostapd.log)"
lab_wait 15 "hostapd control socket" test -S "/var/run/hostapd/$NAC_PORT_IFACE" || lab_die "hostapd control socket missing"
# hostapd_cli runs the action script for every event (authorised / disconnected).
hostapd_cli -i "$NAC_PORT_IFACE" -a /shared/switch/nac-event.sh -B -P /var/run/hostapd_cli-lab.pid >/dev/null
lab_log "hostapd is listening on $NAC_PORT_IFACE; RADIUS server $IP_RADIUS:1812"
