#!/bin/bash
# CNSA 2.0: EAP-TTLS/PAP over TLS 1.3 (ML-KEM-1024, ML-DSA-87, AES-256-GCM-SHA384) on nacclient.
# Run INSIDE the nacclient machine:  bash /shared/cnsa2/nacclient-cnsa2-start.sh
# Credentials default to the SQL user already used by /shared/wpa_supplicant-wired.conf
# (override with CNSA2_USER / CNSA2_PASS).
set -e

SSLCNF=/etc/cnsa2-openssl.cnf
CONF=/etc/wpa_supplicant-cnsa2.conf
SRC=/shared/wpa_supplicant-wired.conf
CA=/shared/radius-cnsa2-ca.crt

get() { sed -nE "s/^[[:space:]]*$1=//p" "$SRC" | head -1 | sed -E 's/^"(.*)"$/\1/'; }
USER_NAME=${CNSA2_USER:-$(get identity)}
USER_PASS=${CNSA2_PASS:-$(get password)}
[ -n "$USER_NAME" ] && [ -n "$USER_PASS" ] || { echo "ERROR: no SQL credentials found"; exit 1; }

cat > "$SSLCNF" <<'EOF'
openssl_conf = openssl_init

[openssl_init]
ssl_conf = ssl_configuration

[ssl_configuration]
system_default = tls_configuration

[tls_configuration]
MinProtocol = TLSv1.3
MaxProtocol = TLSv1.3
Groups = MLKEM1024
SignatureAlgorithms = mldsa87
Ciphersuites = TLS_AES_256_GCM_SHA384
EOF

umask 077
cat > "$CONF" <<EOF
ctrl_interface=/run/wpa_supplicant
ap_scan=0

network={
    key_mgmt=IEEE8021X
    eap=TTLS

    anonymous_identity="anonymous"
    identity="$USER_NAME"
    password="$USER_PASS"

    ca_cert="$CA"
    domain_match="radius.kathara.lab"

    phase1="tls_disable_tlsv1_0=1 tls_disable_tlsv1_1=1 tls_disable_tlsv1_2=1 tls_disable_tlsv1_3=0"

    phase2="auth=PAP"

    eapol_flags=0
}
EOF
chmod 600 "$CONF"
umask 022

# CA certificate is written by radius-cnsa2-setup.sh
for i in $(seq 1 30); do [ -f "$CA" ] && break; sleep 1; done
ls -l "$CA"

pkill -x wpa_supplicant || true
sleep 1
mkdir -p /run/wpa_supplicant
ip link set eth0 up
ip -4 addr flush dev eth0

OPENSSL_CONF="$SSLCNF" \
wpa_supplicant \
    -B \
    -D wired \
    -i eth0 \
    -c "$CONF" \
    -f /tmp/wpa-cnsa2.log \
    -dd

# wait for authorization, then for DHCP (nac-client-dhcp.sh)
for i in $(seq 1 60); do
    wpa_cli -p /run/wpa_supplicant -i eth0 status 2>/dev/null | grep -q 'suppPortStatus=Authorized' && break
    sleep 1
done
for i in $(seq 1 30); do
    ip -4 addr show eth0 | grep -q 'inet ' && break
    sleep 1
done

wpa_cli -p /run/wpa_supplicant -i eth0 status
