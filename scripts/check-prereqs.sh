#!/usr/bin/env bash
# Read-only check of the host before the first `kathara lstart`. It changes nothing.
#
#   scripts/check-prereqs.sh
#
# [ OK ] fine   [WARN] works, but read the note   [FAIL] the lab will not start
# Exit status: 1 when at least one check failed. (ai-agent/scripts/check-prereqs.sh
# does the same for the AI assistant: Ollama, Open WebUI, Open Terminal.)
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FAILS=0; WARNS=0
ok()   { printf '[ OK ] %s\n' "$*"; }
warn() { printf '[WARN] %s\n' "$*"; WARNS=$((WARNS + 1)); }
bad()  { printf '[FAIL] %s\n' "$*"; FAILS=$((FAILS + 1)); }
note() { printf '       %s\n' "$*"; }
have() { command -v "$1" >/dev/null 2>&1; }

echo "== Host =="
printf '       kernel: %s\n' "$(uname -r)"
if grep -qi microsoft /proc/version 2>/dev/null; then
    ok "WSL2 detected"
    note "Docker Engine must run inside WSL2 (or Docker Desktop with WSL integration enabled)."
fi
mem_gib="$(awk '/MemTotal/ {printf "%.1f", $2/1048576}' /proc/meminfo 2>/dev/null || echo 0)"
if awk -v m="$mem_gib" 'BEGIN { exit !(m >= 6) }'; then
    ok "memory: ${mem_gib} GiB"
else
    warn "memory: ${mem_gib} GiB; ten nodes plus MariaDB are happier with 6 GiB or more (WSL2: .wslconfig, memory=)"
fi

echo
echo "== Docker =="
if have docker; then
    if dv="$(docker version --format '{{.Server.Version}}' 2>/dev/null)" && [ -n "$dv" ]; then
        ok "Docker Engine $dv is reachable"
        gw="$(docker network inspect bridge --format '{{(index .IPAM.Config 0).Gateway}}' 2>/dev/null)"
        if [ "$gw" = 172.17.0.1 ]; then
            ok "default bridge gateway is 172.17.0.1 (where the lab expects the SQL server)"
        else
            warn "default bridge gateway is '${gw:-unknown}', not 172.17.0.1"
            note "The nodes find the SQL server through their bridged interface automatically."
            note "Start the database with DB_BIND=<that address> scripts/db-up.sh."
        fi
    else
        bad "docker CLI found, but the daemon is not reachable (service stopped, or no permission: docker group)"
    fi
    if docker compose version >/dev/null 2>&1; then ok "docker compose plugin present"; else bad "docker compose plugin is missing (needed by scripts/db-up.sh)"; fi
else
    bad "docker is not installed"
fi

echo
echo "== Kathara =="
if have kathara; then
    kv="$(kathara --version 2>/dev/null | head -n 1)"
    case "$kv" in
        *\ 3.*|3.*) ok "kathara $kv" ;;
        *) warn "kathara version '$kv': the lab was developed with Kathara 3.9; the lab.conf options it uses need Kathara 3" ;;
    esac
else
    bad "kathara is not installed"
fi

echo
echo "== Kernel features of the Docker host =="
kernel_has() { # kernel_has MODULE CONFIG_SYMBOL
    [ -d "/sys/module/$1" ] && return 0
    grep -q "^$1 " /proc/modules 2>/dev/null && return 0
    modinfo "$1" >/dev/null 2>&1 && return 0
    [ -r /proc/config.gz ] && zcat /proc/config.gz 2>/dev/null | grep -qE "^$2=(y|m)" && return 0
    return 1
}
if kernel_has 8021q CONFIG_VLAN_8021Q; then
    ok "802.1Q VLAN support (the firewall's eth0.10 to eth0.40 sub-interfaces)"
else
    bad "802.1Q VLAN support was not found; the firewall cannot create its VLAN interfaces"
    note "WSL2: the stock kernel may lack it. Use a kernel with CONFIG_VLAN_8021Q, or 'sudo modprobe 8021q'."
fi
if kernel_has openvswitch CONFIG_OPENVSWITCH; then
    ok "Open vSwitch kernel datapath is available (the switch node uses it)"
else
    warn "Open vSwitch kernel module not found: the switch node falls back to the userspace datapath"
    note "That works, but is slower, and needs the /dev/net/tun device inside the container."
    note "Alternatively: 'sudo modprobe openvswitch' on the Docker host. OVS_DATAPATH in shared/lab.env forces a mode."
fi
if [ -c /dev/net/tun ]; then ok "/dev/net/tun exists"; else warn "/dev/net/tun is missing on the host (only needed for the userspace datapath)"; fi

echo
echo "== Tools used by the helper scripts =="
if have openssl; then ok "$(openssl version)"; else bad "openssl is missing (scripts/init-secrets.sh)"; fi
if have curl; then ok "curl"; else warn "curl is missing (scripts/verify-lab.sh host checks)"; fi
if have ss; then ok "ss"; else warn "ss is missing (port check below is skipped)"; fi

echo
echo "== Host ports the lab publishes =="
if have ss; then
    lab_ports=""
    if have docker; then lab_ports="$(docker ps --filter label=app=kathara --format '{{.Ports}}' 2>/dev/null)"; fi
    for p in 8080 8443 5636; do
        if ss -ltn 2>/dev/null | awk '{print $4}' | grep -qE "[:.]$p\$"; then
            if printf '%s' "$lab_ports" | grep -q ":$p->"; then
                ok "TCP port $p is published by a Kathara lab that is already running"
            else
                bad "TCP port $p is already in use on this host (lab.conf publishes it)"
            fi
        else
            ok "TCP port $p is free"
        fi
    done
    note "Kathara publishes these on all host interfaces. On an untrusted network, restrict them with a host firewall."
fi

echo
echo "== Lab files =="
if [ -f "$ROOT/lab.conf" ]; then ok "lab.conf found"; else bad "lab.conf not found in $ROOT"; fi
if have docker && docker version >/dev/null 2>&1; then
    for img in openwrt node dns kali; do
        if docker image inspect "ns-lab/$img:latest" >/dev/null 2>&1; then ok "image ns-lab/$img:latest is built"; else bad "image ns-lab/$img:latest is missing: run scripts/build-images.sh $img"; fi
    done
fi
missing=""
for s in radius-shared-secret db-password db-root-password db-admin-password nac-user-password dns-admin-password evebox-admin-password; do
    [ -s "$ROOT/shared/secrets/$s" ] || missing="$missing $s"
done
for f in ca.crt radius.crt radius.key webserver.crt webserver.key; do
    [ -s "$ROOT/shared/pki/$f" ] || missing="$missing pki/$f"
done
if [ -z "$missing" ]; then ok "secrets and certificates exist (shared/secrets, shared/pki)"; else bad "missing:$missing: run scripts/init-secrets.sh"; fi

echo
echo "== SQL backend (informational) =="
if have docker && docker version >/dev/null 2>&1; then
    if (exec 3<>/dev/tcp/172.17.0.1/3306) 2>/dev/null; then
        ok "something listens on 172.17.0.1:3306 (the RADIUS database, if you ran scripts/db-up.sh)"
    else
        warn "nothing listens on 172.17.0.1:3306: run scripts/db-up.sh before starting the lab"
    fi
fi

echo
printf '%d failed, %d warning(s)\n' "$FAILS" "$WARNS"
[ "$FAILS" -eq 0 ]
