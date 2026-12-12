# Executed automatically by shared/firewall-autostart.sh using /bin/ash -e.
# ============================================================
# 1. CONFIGURE WAN & DNS
# ============================================================

# shared/firewall-autostart.sh supplies these from eth1 before any network restart.
: "${WAN_IPADDR:?Run this file through shared/firewall-autostart.sh; initial WAN address is required}"
: "${WAN_NETMASK:?Initial WAN netmask is required}"
: "${WAN_GATEWAY:?Initial WAN gateway is required}"
: "${WAN_PREFIX:?Initial WAN prefix is required}"

uci set network.wan='interface'
uci set network.wan.proto='static'
uci set network.wan.device='eth1'
uci set network.wan.ipaddr="$WAN_IPADDR"
uci set network.wan.netmask="$WAN_NETMASK"
uci set network.wan.gateway="$WAN_GATEWAY"
uci set network.wan.dns='8.8.8.8 1.1.1.1'

uci commit network
#/etc/init.d/network restart

sleep 1

echo "nameserver 8.8.8.8" > /etc/resolv.conf
echo "nameserver 1.1.1.1" >> /etc/resolv.conf

sleep 1


# ============================================================
# 2. ALLOW LuCI ACCESS FROM WAN
# ============================================================

uci -q delete firewall.allow_luci_wan || true

uci set firewall.allow_luci_wan='rule'
uci set firewall.allow_luci_wan.name='Allow-LuCI-WAN'
uci set firewall.allow_luci_wan.src='wan'
uci set firewall.allow_luci_wan.proto='tcp'
uci set firewall.allow_luci_wan.dest_port='80'
uci set firewall.allow_luci_wan.target='ACCEPT'

uci commit firewall
/etc/init.d/firewall restart

sleep 1


# ============================================================
# 3. REMOVE DEFAULT LAN CONFIGURATION
# ============================================================

uci -q delete network.lan || true


# ============================================================
# 4. CONFIGURE VLAN 10
#    Server Network: 10.34.10.0/24
# ============================================================

uci set network.vlan10='interface'
uci set network.vlan10.device='eth0.10'
uci set network.vlan10.proto='static'
uci set network.vlan10.ipaddr='10.34.10.1'
uci set network.vlan10.netmask='255.255.255.0'


# ============================================================
# 5. CONFIGURE VLAN 20
#    User Network: 10.34.20.0/24
# ============================================================

uci set network.vlan20='interface'
uci set network.vlan20.device='eth0.20'
uci set network.vlan20.proto='static'
uci set network.vlan20.ipaddr='10.34.20.1'
uci set network.vlan20.netmask='255.255.255.0'


# ============================================================
# 6. CONFIGURE VLAN 30
#    Kali/Admin Network: 10.34.30.0/24
# ============================================================

uci set network.vlan30='interface'
uci set network.vlan30.device='eth0.30'
uci set network.vlan30.proto='static'
uci set network.vlan30.ipaddr='10.34.30.1'
uci set network.vlan30.netmask='255.255.255.0'

# ============================================================
# 6.3 CONFIGURE DHCP VLAN 30
#    
# ============================================================
uci set dhcp.vlan30='dhcp'
uci set dhcp.vlan30.interface='vlan30'
uci set dhcp.vlan30.start='100'
uci set dhcp.vlan30.limit='101'
uci set dhcp.vlan30.leasetime='12h'
uci set dhcp.vlan30.ignore='0'
uci set dhcp.vlan30.dhcpv4='server'
uci set dhcp.vlan30.force='1'
uci commit dhcp

# ============================================================
# 6.4 CONFIGURE VLAN 40
#    NAC client network (802.1X): 10.34.40.0/24
# ============================================================

uci set network.vlan40='interface'
uci set network.vlan40.device='eth0.40'
uci set network.vlan40.proto='static'
uci set network.vlan40.ipaddr='10.34.40.1'
uci set network.vlan40.netmask='255.255.255.0'

uci set dhcp.vlan40='dhcp'
uci set dhcp.vlan40.interface='vlan40'
uci set dhcp.vlan40.start='100'
uci set dhcp.vlan40.limit='101'
uci set dhcp.vlan40.leasetime='12h'
uci set dhcp.vlan40.ignore='0'
uci set dhcp.vlan40.dhcpv4='server'
uci set dhcp.vlan40.force='1'
uci -q delete dhcp.vlan40.dhcp_option || true
uci add_list dhcp.vlan40.dhcp_option='6,10.34.10.53'
uci commit dhcp

# Apply VLAN network configuration

uci commit network
#/etc/init.d/network restart

sleep 1


# ============================================================
# 7. CREATE INTERNAL VLAN FIREWALL ZONE
# ============================================================
#
# All three VLANs are placed in the same firewall zone.
# Forwarding is ACCEPT so inter-VLAN routing is initially
# permitted for the routing exercise.
#

uci -q delete firewall.vlans || true

uci set firewall.vlans='zone'
uci set firewall.vlans.name='vlans'

uci add_list firewall.vlans.network='vlan10'
uci add_list firewall.vlans.network='vlan20'
uci add_list firewall.vlans.network='vlan30'
uci add_list firewall.vlans.network='vlan40'

uci set firewall.vlans.input='ACCEPT'
uci set firewall.vlans.output='ACCEPT'
uci set firewall.vlans.forward='ACCEPT'


# ============================================================
# 8. ALLOW VLANs TO ACCESS WAN
# ============================================================
#
# The existing WAN firewall zone provides NAT/MASQUERADE.
#

uci -q delete firewall.vlans_wan || true

uci set firewall.vlans_wan='forwarding'
uci set firewall.vlans_wan.src='vlans'
uci set firewall.vlans_wan.dest='wan'


# ============================================================
# 9. PORT FORWARD FOR USERMACHINE WEBTOP
# ============================================================
#
# OpenWrt WAN TCP 3000
#          |
#          | DNAT
#          v
# VLAN 20 Usermachine
# 10.34.20.2:3000
#

uci -q delete firewall.webtop_forward || true

uci set firewall.webtop_forward='redirect'
uci set firewall.webtop_forward.name='Webtop-Port-Forward'
uci set firewall.webtop_forward.src='wan'
uci set firewall.webtop_forward.src_dport='3000'
uci set firewall.webtop_forward.dest='vlans'
uci set firewall.webtop_forward.dest_ip='10.34.20.2'
uci set firewall.webtop_forward.dest_port='3000'
uci set firewall.webtop_forward.proto='tcp'
uci set firewall.webtop_forward.target='DNAT'


# ============================================================
# 10. APPLY FIREWALL CONFIGURATION
# ============================================================

uci commit firewall
/etc/init.d/firewall restart

# ============================================================
# 11. CONFIGURE WIREGUARD VPN
# ============================================================

echo "Configuring WireGuard VPN..."

WG_CONF="/shared/wireguard-client.conf"

if [ ! -r "$WG_CONF" ]; then
    echo "ERROR: Missing WireGuard configuration: $WG_CONF"
    exit 1
fi

# Extract values from UniFi configuration
WG_PRIVATE_KEY=$(sed -n 's/^PrivateKey *= *//p' "$WG_CONF" | head -n 1)
WG_PUBLIC_KEY=$(sed -n 's/^PublicKey *= *//p' "$WG_CONF" | head -n 1)
#WG_PRESHARED_KEY=$(sed -n 's/^PresharedKey *= *//p' "$WG_CONF" | head -n 1)

# Validate required keys
[ -n "$WG_PRIVATE_KEY" ] || exit 1
[ -n "$WG_PUBLIC_KEY" ] || exit 1

# Remove previous WireGuard configuration
ifdown wg0 2>/dev/null || true
uci -q delete network.wg0 || true
uci -q delete network.unifi || true

# Configure WireGuard interface
uci set network.wg0='interface'
uci set network.wg0.proto='wireguard'
uci set network.wg0.private_key="$WG_PRIVATE_KEY"
uci add_list network.wg0.addresses='192.168.3.2/32'

# Configure UniFi peer
uci set network.unifi='wireguard_wg0'
uci set network.unifi.public_key="$WG_PUBLIC_KEY"
uci set network.unifi.endpoint_host='195.158.3.41'
uci set network.unifi.endpoint_port='60001'
uci set network.unifi.persistent_keepalive='25'

#if [ -n "$WG_PRESHARED_KEY" ]; then
#    uci set network.unifi.preshared_key="$WG_PRESHARED_KEY"
#fi

# Split-tunnel routing
uci add_list network.unifi.allowed_ips='192.168.3.0/24'
uci set network.unifi.route_allowed_ips='1'


uci set network.wg0.listen_port='51823'
# Save and activate
uci commit network

/etc/init.d/network restart
sleep 3

ifup wg0


# ============================================================
# 12. DISPLAY CONFIGURATION
# ============================================================

echo ""
echo "============================================"
echo " OpenWrt Kathara configuration completed"
echo "============================================"
echo ""
echo "WAN:"
echo "  eth1"
echo "  $WAN_IPADDR/$WAN_PREFIX"
echo "  Gateway: $WAN_GATEWAY"
echo ""
echo "VLAN 10:"
echo "  eth0.10"
echo "  10.34.10.1/24"
echo ""
echo "VLAN 20:"
echo "  eth0.20"
echo "  10.34.20.1/24"
echo ""
echo "VLAN 30:"
echo "  eth0.30"
echo "  10.34.30.1/24"
echo ""
echo "VLAN 40 (NAC):"
echo "  eth0.40"
echo "  10.34.40.1/24"
echo ""
echo "Webtop port forwarding:"
echo "  WAN:3000 -> 10.34.20.2:3000"
echo ""
# ============================================================
# 9. DHCP (dnsmasq) WITHOUT procd jail
#    In Kathara/Docker the procd jail fails (pivot_root, cgroup) and
#    dnsmasq crash-loops, so no DHCPv4 is served. Run it directly.
# ============================================================

/etc/init.d/dnsmasq restart >/dev/null 2>&1 || true
sleep 1
/etc/init.d/dnsmasq stop >/dev/null 2>&1 || true
sleep 1
DNSMASQ_CFG=$(ls /var/etc/dnsmasq.conf.* 2>/dev/null | head -n 1)
if [ -n "$DNSMASQ_CFG" ]; then
    mkdir -p /var/run/dnsmasq /tmp/dnsmasq.d
    dnsmasq -C "$DNSMASQ_CFG" || echo "WARNING: dnsmasq failed to start"
else
    echo "WARNING: dnsmasq config not found, DHCP not started"
fi

echo "OpenWrt Kathara firewall started."
echo "WireGuard configuration completed."
