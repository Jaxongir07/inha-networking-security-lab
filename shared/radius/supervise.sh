#!/bin/bash
# Keeps FreeRADIUS running. The SQL module connects at start-up, so wait for the
# database first (the compose stack may be started after the lab) and restart the
# server if it ever exits.
LAB_NODE=radius
. /shared/lib/common.sh

warned=0
while true; do
    if ! nc -z -w 2 "$DB_HOST" "$DB_PORT" 2>/dev/null; then
        if [ "$warned" -eq 0 ]; then
            lab_log "waiting for MariaDB at $DB_HOST:$DB_PORT (start it with scripts/db-up.sh on the host)"
            warned=1
        fi
        sleep 3
        continue
    fi
    warned=0
    # The check connects to the database too, which is why it runs here and not in init.sh.
    if ! freeradius -C -d /etc/freeradius/lab > /tmp/freeradius-check.log 2>&1; then
        lab_log "configuration check FAILED; last lines of /tmp/freeradius-check.log:"
        tail -n 12 /tmp/freeradius-check.log
        sleep 10
        continue
    fi
    lab_log "starting freeradius"
    freeradius -f -d /etc/freeradius/lab
    lab_log "freeradius exited with status $?; restarting in 3 s"
    sleep 3
done
