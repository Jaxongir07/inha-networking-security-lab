# Shared POSIX sh helpers for the lab scripts (works in bash, dash and BusyBox ash).
# Usage:  LAB_NODE=switch; . /shared/lib/common.sh
#
# Secrets are only ever passed by file name, never as command-line arguments, and
# helper scripts that touch them are executed (not sourced) so that the
# `set -x` tracing Kathara adds to *.startup files does not echo them.

. /shared/lab.env

lab_log() {
    printf '%s %s: %s\n' "$(date '+%H:%M:%S')" "${LAB_NODE:-$(hostname)}" "$*"
}

lab_die() {
    lab_log "ERROR: $*" >&2
    exit 1
}

# lab_wait SECONDS "what we wait for" command [args...]
lab_wait() {
    _w_max=$1; _w_what=$2; shift 2
    _w_i=0
    until "$@" >/dev/null 2>&1; do
        _w_i=$((_w_i + 1))
        if [ "$_w_i" -ge "$_w_max" ]; then
            lab_log "timeout after ${_w_max}s waiting for: $_w_what"
            return 1
        fi
        sleep 1
    done
}

# lab_need_secrets NAME... aborts the calling script if a secret file is missing.
# (Do not call it inside $(...): the abort must happen in the calling shell.)
lab_need_secrets() {
    for _s in "$@"; do
        [ -s "/shared/secrets/$_s" ] || lab_die "secret '$_s' is missing; run scripts/init-secrets.sh on the host, then restart the lab"
    done
}

# lab_iface_gw IFACE -> prints the IPv4 default gateway reachable through IFACE.
lab_iface_gw() {
    ip -4 route show default dev "$1" 2>/dev/null | awk '{print $3; exit}'
}

# Directory for non-secret runtime logs that the host (and the AI assistant) can read.
lab_logdir() {
    mkdir -p "/shared/logs/$1"
    printf '%s\n' "/shared/logs/$1"
}
