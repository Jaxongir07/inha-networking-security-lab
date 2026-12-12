#!/bin/ash
# Local-lab autostart: supply WAN parameters for eth1, then run the OpenWrt
# routing/firewall config. The original invoked the config with `/bin/ash -e`;
# for the isolated local lab we drop -e so the WireGuard-out step (whose peer
# 195.158.3.41 is unreachable here) cannot abort VLAN/firewall/NAT setup.

sleep 2

# Bring up the WAN interface.
ip link set eth1 up 2>/dev/null

# Static WAN parameters for the isolated lab (no real upstream).
export WAN_IPADDR=203.0.113.2
export WAN_NETMASK=255.255.255.0
export WAN_GATEWAY=203.0.113.1
export WAN_PREFIX=24

/bin/ash /shared/openwrt-firewall.sh
