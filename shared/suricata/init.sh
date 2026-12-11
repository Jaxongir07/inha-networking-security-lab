#!/bin/bash
# Bring up Suricata as a transparent inline IPS. Called by suricata.startup.
set -u
LAB_NODE=suricata
. /shared/lib/common.sh

lab_logdir suricata >/dev/null
CONF=/shared/suricata/suricata.yaml

for i in eth0 eth1; do
    ip link set "$i" up promisc on
    # Segmentation/receive offloads would hand Suricata frames larger than the MTU,
    # which cannot be forwarded again. Best effort: not every driver exposes them.
    ethtool -K "$i" gro off lro off tso off gso off rx off tx off >/dev/null 2>&1 || true
done

mkdir -p /var/run/suricata
if ! suricata -T -c "$CONF" -k none > /tmp/suricata-test.log 2>&1; then
    tail -n 20 /tmp/suricata-test.log
    lab_die "Suricata configuration/rule test failed"
fi
pkill -x suricata 2>/dev/null; sleep 1
suricata -c "$CONF" --af-packet -k none --pidfile /var/run/suricata/suricata.pid -D \
    || lab_die "Suricata failed to start"
lab_wait 30 "Suricata to open its capture sockets" test -S /var/run/suricata/suricata-command.socket \
    || lab_log "WARNING: command socket not found yet; check /shared/logs/suricata/suricata.log"
lab_log "Suricata inline IPS running: eth0 <-> eth1; rules: $(grep -c '^\(alert\|drop\)' /shared/suricata/rules/lab.rules); events: /shared/logs/suricata/eve.json"
