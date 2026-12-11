# OpenWrt firewall/router image for the lab.
#
# The stock openwrt/rootfs image starts a bare shell as PID 1 (no procd, netifd,
# ubus, fw4 or dnsmasq), so UCI network/firewall/DHCP configuration would never
# be applied. This image makes procd the init process and adapts OpenWrt to run
# as an unprivileged container:
#
#   * /sbin/init (procd) is the container command.
#   * /lib/preinit/05_lab_logdir creates /tmp/log as soon as procd has mounted its
#     own tmpfs on /tmp. Kathara redirects the node startup script to
#     /var/log/startup.log (/var is a symlink to /tmp on OpenWrt) and would
#     otherwise lose a race against the normal boot sequence.
#   * procd's ujail sandbox needs pivot_root, which a normal container may not
#     do, so the jail request is removed from the init script of the one service
#     the lab uses that asks for it (dnsmasq). Services the lab does not use
#     (odhcpd, sysntpd, dropbear, uhttpd, cron, ...) are not started.
ARG OPENWRT_TAG=x86-64-25.12.6
FROM openwrt/rootfs:${OPENWRT_TAG}

COPY preinit-lab-logdir /lib/preinit/05_lab_logdir

# Disabling services: "/etc/init.d/<svc> disable" cannot run at build time (it needs
# /var/lock, which only exists once procd has mounted tmpfs), so the rc.d links are
# removed directly. The build fails if a link survives, so this cannot fail silently.
RUN set -eu; \
    sed -i '/procd_add_jail/d' /etc/init.d/dnsmasq; \
    for svc in odhcpd sysntpd dropbear uhttpd cron gpio_switch led packet_steering; do \
        rm -f /etc/rc.d/S??"$svc" /etc/rc.d/K??"$svc"; \
    done; \
    left="$(ls /etc/rc.d | grep -E '(odhcpd|sysntpd|dropbear|uhttpd|cron|gpio_switch|led|packet_steering)$' | grep '^S' || true)"; \
    [ -z "$left" ] || { echo "services still enabled: $left" >&2; exit 1; }; \
    ! grep -q procd_add_jail /etc/init.d/dnsmasq

CMD ["/sbin/init"]
