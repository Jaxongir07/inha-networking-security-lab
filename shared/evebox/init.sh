#!/bin/bash
# Start EveBox on port 5636, reading Suricata's eve.json from the shared directory.
# Called by evebox.startup. The web UI requires a login: user "admin" with the
# password in shared/secrets/evebox-admin-password.
set -u
LAB_NODE=evebox
. /shared/lib/common.sh
lab_need_secrets evebox-admin-password

EVE="$(lab_logdir suricata)/eve.json"
DATA=/var/lib/evebox
mkdir -p "$DATA"
touch "$EVE"

# The password is passed on the command line of a short-lived process inside this
# container only (EveBox offers no stdin or file option).
evebox config users rm -D "$DATA" --username admin >/dev/null 2>&1
evebox config users add -D "$DATA" --username admin --password "$(cat /shared/secrets/evebox-admin-password)" >/dev/null 2>&1 \
    || lab_die "could not create the EveBox admin user"

pkill -x evebox 2>/dev/null; sleep 1
setsid nohup evebox server --sqlite -D "$DATA" --host 0.0.0.0 --port 5636 --no-tls --input "$EVE" \
    > /var/log/evebox.log 2>&1 < /dev/null &
lab_wait 30 "EveBox web UI" curl -s -o /dev/null -m 2 http://127.0.0.1:5636/ || lab_die "EveBox did not start (see /var/log/evebox.log)"
lab_log "EveBox is up on port 5636 (published on the host as http://127.0.0.1:5636), reading $EVE"
