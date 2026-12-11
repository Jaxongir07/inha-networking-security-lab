#!/usr/bin/env bash
# Generate the lab's secrets and PKI. Idempotent: existing files are kept unless
# --force is given. Nothing is printed except file names.
#
# Output (both directories are git-ignored and mode 0700):
#   shared/secrets/   RADIUS shared secret, SQL passwords, NAC test password,
#                     DNS and EveBox admin passwords
#   shared/pki/       lab root CA, FreeRADIUS server cert, web server cert
#                     (EC P-384, SHA-384)
#
# Everything under shared/ is visible to every lab container (Kathara copies the
# lab directory to /hostlab and mounts shared/ at /shared). That is acceptable for
# a lab on a trusted workstation; never reuse these values elsewhere.
set -euo pipefail
umask 077

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FORCE=0
[ "${1:-}" = "--force" ] && FORCE=1

# shellcheck source=/dev/null
. "$ROOT/shared/lab.env"
SEC="$ROOT/shared/secrets"
PKI="$ROOT/shared/pki"
mkdir -p "$SEC" "$PKI"
chmod 700 "$SEC" "$PKI"

command -v openssl >/dev/null || { echo "openssl is required" >&2; exit 1; }

rand() { # rand LENGTH -> alphanumeric string, safe for SQL, URLs and shell
    local out=""
    while [ "${#out}" -lt "$1" ]; do
        out+="$(openssl rand -base64 48 | tr -d '/+=\n')"
    done
    printf '%s' "${out:0:$1}"
}

gen_secret() { # gen_secret NAME LENGTH
    local f="$SEC/$1"
    if [ -s "$f" ] && [ "$FORCE" -ne 1 ]; then
        echo "keep    secrets/$1"
    else
        rand "$2" > "$f"
        chmod 600 "$f"
        echo "created secrets/$1"
    fi
}

gen_secret radius-shared-secret 40
gen_secret db-password          32
gen_secret db-root-password     32
gen_secret db-admin-password    32
gen_secret nac-user-password    24
gen_secret dns-admin-password   24
gen_secret evebox-admin-password 24

# --- PKI -----------------------------------------------------------------------
if [ -s "$PKI/ca.crt" ] && [ -s "$PKI/ca.key" ] && [ "$FORCE" -ne 1 ]; then
    echo "keep    pki/ca.crt"
else
    openssl ecparam -name secp384r1 -genkey -noout -out "$PKI/ca.key"
    openssl req -x509 -new -key "$PKI/ca.key" -sha384 -days 3650 \
        -subj "/O=Kathara Lab/CN=Kathara Lab Root CA" \
        -addext "basicConstraints=critical,CA:TRUE,pathlen:0" \
        -addext "keyUsage=critical,keyCertSign,cRLSign" \
        -out "$PKI/ca.crt"
    echo "created pki/ca.crt, pki/ca.key"
fi

issue() { # issue NAME COMMON_NAME SAN
    local name="$1" cn="$2" san="$3" tmp
    if [ -s "$PKI/$name.crt" ] && [ -s "$PKI/$name.key" ] && [ "$FORCE" -ne 1 ]; then
        echo "keep    pki/$name.crt"
        return
    fi
    tmp="$(mktemp -d)"
    openssl ecparam -name secp384r1 -genkey -noout -out "$PKI/$name.key"
    openssl req -new -key "$PKI/$name.key" -subj "/O=Kathara Lab/CN=$cn" -out "$tmp/req.csr"
    cat > "$tmp/ext.cnf" <<EXT
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature,keyAgreement
extendedKeyUsage=serverAuth
subjectAltName=$san
EXT
    openssl x509 -req -in "$tmp/req.csr" -CA "$PKI/ca.crt" -CAkey "$PKI/ca.key" -CAcreateserial \
        -sha384 -days 825 -extfile "$tmp/ext.cnf" -out "$PKI/$name.crt" 2>/dev/null
    rm -rf "$tmp"
    echo "created pki/$name.crt, pki/$name.key"
}

issue radius    "radius.$LAB_DOMAIN"    "DNS:radius.$LAB_DOMAIN,IP:$IP_RADIUS"
issue webserver "webserver.$LAB_DOMAIN" "DNS:webserver.$LAB_DOMAIN,DNS:www.$LAB_DOMAIN,IP:$IP_WEB"

chmod 600 "$PKI"/*.key "$SEC"/* 2>/dev/null || true
echo "ok: $(find "$SEC" -type f | wc -l) secrets, $(find "$PKI" -name '*.crt' | wc -l) certificates"
