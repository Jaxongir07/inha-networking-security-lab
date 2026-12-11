#!/bin/bash
# FreeRADIUS node bring-up. Called by radius.startup.
#
# Builds a complete, minimal FreeRADIUS configuration in /etc/freeradius/lab from
# shared/lab.env and shared/secrets, then starts a supervisor that keeps the
# server running once the SQL backend is reachable.
#
# Secrets are written only into root:freerad 0640 files; they never appear on a
# command line or in the startup trace (this script is executed, not sourced).
set -u
LAB_NODE=radius
. /shared/lib/common.sh
lab_need_secrets radius-shared-secret db-password
[ -s /shared/pki/radius.key ] || lab_die "PKI files are missing; run scripts/init-secrets.sh on the host, then restart the lab"

CONF=/etc/freeradius/lab
LOGDIR=/var/log/freeradius

# --- network: link to the switch, plus the Docker-bridged interface ------------
ip addr replace "$IP_RADIUS/24" dev eth0
ip link set eth0 up
BR_IF=eth1                       # Kathara puts the "bridged" interface last
ip link set "$BR_IF" up 2>/dev/null || true

if [ -z "$DB_HOST" ]; then
    DB_HOST="$(lab_iface_gw "$BR_IF")"
    if [ -z "$DB_HOST" ]; then
        _a="$(ip -4 -o addr show dev "$BR_IF" | awk '{print $4}' | cut -d/ -f1 | head -n1)"
        [ -n "$_a" ] && DB_HOST="${_a%.*}.1"
    fi
    [ -n "$DB_HOST" ] || DB_HOST=172.17.0.1
fi
lab_log "SQL backend: $DB_HOST:$DB_PORT (database $DB_NAME, user $DB_USER)"

# --- configuration -----------------------------------------------------------------
umask 027
rm -rf "$CONF"
mkdir -p "$CONF/mods-enabled" "$CONF/sites-enabled" "$CONF/certs" "$LOGDIR" /var/run/freeradius

cp /shared/pki/ca.crt /shared/pki/radius.crt /shared/pki/radius.key "$CONF/certs/"

cat > "$CONF/radiusd.conf" <<CONFEOF
prefix = /usr
exec_prefix = /usr
sysconfdir = /etc
localstatedir = /var
sbindir = \${exec_prefix}/sbin
logdir = $LOGDIR
raddbdir = $CONF
name = freeradius
confdir = \${raddbdir}
modconfdir = /etc/freeradius/3.0/mods-config
certdir = \${confdir}/certs
cadir = \${confdir}/certs
run_dir = \${localstatedir}/run/\${name}
db_dir = \${raddbdir}
libdir = /usr/lib/freeradius
pidfile = \${run_dir}/\${name}.pid
max_request_time = 30
cleanup_delay = 5
max_requests = 4096
hostname_lookups = no
checkrad = \${sbindir}/checkrad

log {
    destination = files
    file = \${logdir}/radius.log
    # One line per Access-Accept / Access-Reject. Attempted passwords are never logged.
    auth = yes
    auth_badpass = no
    auth_goodpass = no
}

security {
    user = freerad
    group = freerad
    allow_core_dumps = no
    max_attributes = 200
    reject_delay = 1
    status_server = no
}

proxy_requests = no
\$INCLUDE clients.conf

thread pool {
    start_servers = 3
    max_servers = 16
    min_spare_servers = 2
    max_spare_servers = 6
}

modules {
    \$INCLUDE mods-enabled/
}

\$INCLUDE sites-enabled/
CONFEOF

{
    printf 'client switch {\n    ipaddr = %s\n    shortname = switch\n    secret = ' "$IP_SWITCH_RADIUS"
    cat /shared/secrets/radius-shared-secret
    printf '\n    require_message_authenticator = yes\n}\n'
    printf 'client localhost {\n    ipaddr = 127.0.0.1\n    shortname = localhost\n    secret = '
    cat /shared/secrets/radius-shared-secret
    printf '\n    require_message_authenticator = no\n}\n'
} > "$CONF/clients.conf"

{
    cat <<SQLEOF
sql {
    dialect = "mysql"
    driver = "rlm_sql_mysql"
    server = "$DB_HOST"
    port = $DB_PORT
    login = "$DB_USER"
SQLEOF
    printf '    password = "'
    tr -d '\n' < /shared/secrets/db-password
    printf '"\n'
    cat <<SQLEOF
    radius_db = "$DB_NAME"

    # FreeRADIUS only authorizes against radcheck/radreply in this lab.
    read_groups = no
    read_profiles = no
    read_clients = no

    acct_table1 = "radacct"
    acct_table2 = "radacct"
    postauth_table = "radpostauth"
    authcheck_table = "radcheck"
    groupcheck_table = "radgroupcheck"
    authreply_table = "radreply"
    groupreply_table = "radgroupreply"
    usergroup_table = "radusergroup"
    client_table = "nas"
    group_attribute = "SQL-Group"
    delete_stale_sessions = no

    pool {
        start = 2
        min = 1
        max = 8
        spare = 2
        uses = 0
        retry_delay = 5
        lifetime = 0
        idle_timeout = 60
        max_retries = 3
    }

    \$INCLUDE \${modconfdir}/\${.:name}/main/\${dialect}/queries.conf
}
SQLEOF
} > "$CONF/mods-enabled/sql"

cat > "$CONF/mods-enabled/pap" <<'PAPEOF'
pap {
    normalise = yes
}
PAPEOF

# The stock SQL queries use %{tolower:...}, which is provided by rlm_expr.
cat > "$CONF/mods-enabled/expr" <<'EXPREOF'
expr {
    safe_characters = "@abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-_: /"
}
EXPREOF

case "$NAC_EAP" in
    md5)
        cat > "$CONF/mods-enabled/eap" <<'EAPEOF'
eap {
    default_eap_type = md5
    timer_expire = 60
    ignore_unknown_eap_types = no
    max_sessions = ${max_requests}
    md5 {
    }
}
EAPEOF
        ;;
    ttls-pap)
        cat > "$CONF/mods-enabled/eap" <<'EAPEOF'
eap {
    default_eap_type = ttls
    timer_expire = 60
    ignore_unknown_eap_types = no
    max_sessions = ${max_requests}

    tls-config tls-common {
        private_key_file = ${certdir}/radius.key
        certificate_file = ${certdir}/radius.crt
        ca_file = ${certdir}/ca.crt
        cipher_list = "DEFAULT"
        cipher_server_preference = no
        tls_min_version = "1.2"
        tls_max_version = "1.3"
        ecdh_curve = ""
    }

    ttls {
        tls = tls-common
        default_eap_type = md5
        copy_request_to_tunnel = no
        use_tunneled_reply = no
        virtual_server = "inner-tunnel"
    }
}
EAPEOF
        ;;
    *)
        lab_die "NAC_EAP must be 'md5' or 'ttls-pap' (found '$NAC_EAP')"
        ;;
esac

cat > "$CONF/sites-enabled/default" <<'SITEEOF'
server default {
    listen {
        type = auth
        ipaddr = *
        port = 1812
    }

    authorize {
        eap {
            ok = return
        }
        sql
        pap
    }

    authenticate {
        Auth-Type PAP {
            pap
        }
        eap
    }

    post-auth {
        eap
        Post-Auth-Type REJECT {
            eap
        }
    }
}
SITEEOF

cat > "$CONF/sites-enabled/inner-tunnel" <<'SITEEOF'
# Tunnelled (inner) authentication for EAP-TTLS: PAP against the SQL user table.
server inner-tunnel {
    authorize {
        sql
        pap
    }

    authenticate {
        Auth-Type PAP {
            pap
        }
    }

    post-auth {
    }
}
SITEEOF

chown -R root:freerad "$CONF"
chmod -R u=rwX,g=rX,o= "$CONF"
chown -R freerad:freerad "$LOGDIR" /var/run/freeradius

# --- supervisor -------------------------------------------------------------------
export DB_HOST DB_PORT
setsid nohup /shared/radius/supervise.sh > /var/log/radius-supervisor.log 2>&1 < /dev/null &
lab_log "supervisor started; FreeRADIUS log: $LOGDIR/radius.log"
