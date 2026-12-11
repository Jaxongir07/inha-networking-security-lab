#!/bin/sh
# hostapd_cli action script: opens or closes the 802.1X port in Open vSwitch.
#   $1 interface   $2 event   $3 station MAC (for AP-STA-* events)
#
#   AP-STA-CONNECTED     -> allow traffic from that MAC on the nac-ovs port
#   AP-STA-DISCONNECTED  -> remove the rule and forget the learned MAC
LAB_NODE=switch
. /shared/lib/common.sh

BR=br0
PORT=nac-ovs
COOKIE=0x4e410001
LOG="$(lab_logdir switch)/nac.log"

event="$2"
mac="$3"

case "$event" in
    AP-STA-CONNECTED|AP-STA-DISCONNECTED) ;;
    *) exit 0 ;;
esac

# hostapd supplies the MAC, but never pass unchecked text to ovs-ofctl.
case "$mac" in
    [0-9a-fA-F][0-9a-fA-F]:[0-9a-fA-F][0-9a-fA-F]:[0-9a-fA-F][0-9a-fA-F]:[0-9a-fA-F][0-9a-fA-F]:[0-9a-fA-F][0-9a-fA-F]:[0-9a-fA-F][0-9a-fA-F]) ;;
    *) echo "$(date '+%F %T') ignored $event with invalid MAC" >> "$LOG"; exit 1 ;;
esac

case "$event" in
    AP-STA-CONNECTED)
        ovs-ofctl add-flow "$BR" "cookie=$COOKIE,priority=300,in_port=$PORT,dl_src=$mac,actions=NORMAL"
        ovs-ofctl mod-port "$BR" "$PORT" flood
        echo "$(date '+%F %T') AUTHORIZED   $mac -> VLAN$VLAN_NAC via $PORT" >> "$LOG"
        ;;
    AP-STA-DISCONNECTED)
        ovs-ofctl del-flows "$BR" "cookie=$COOKIE/-1,in_port=$PORT,dl_src=$mac"
        if ! ovs-ofctl dump-flows "$BR" "cookie=$COOKIE/-1" 2>/dev/null | grep -q "dl_src="; then
            ovs-ofctl mod-port "$BR" "$PORT" no-flood
        fi
        ovs-appctl fdb/flush "$BR" >/dev/null 2>&1
        echo "$(date '+%F %T') DEAUTHORIZED $mac" >> "$LOG"
        ;;
esac
