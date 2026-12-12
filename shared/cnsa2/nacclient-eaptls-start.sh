#!/bin/bash
# EAP-TLS with a client certificate on nacclient (ML-DSA-87, TLS 1.3, ML-KEM-1024).
# No SQL username/password: wpa_supplicant uses only the certificate and its private key.
# Run INSIDE the nacclient machine:  bash /shared/cnsa2/nacclient-eaptls-start.sh
set -e

SSLCNF=/etc/cnsa2-openssl.cnf
CONF=/etc/wpa_supplicant-eaptls.conf
DIR=/shared/eaptls
IDENTITY=${CLIENT_CN:-nacclient.kathara.lab}

for i in $(seq 1 30); do [ -f "$DIR/nacclient.crt" ] && [ -f "$DIR/nacclient.key" ] && [ -f "$DIR/ca.crt" ] && break; sleep 1; done
[ -f "$DIR/nacclient.crt" ] || { echo "ERROR: run radius-eaptls-setup.sh on radius first"; exit 1; }
ls -l "$DIR"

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
    eap=TLS

    identity="$IDENTITY"

    # Trust anchor = Server CA only. The Client CA that issued nacclient.crt is not known here,
    # so OpenSSL sends just the leaf (~12 KB incl. CertificateVerify), under FreeRADIUS's
    # 16384-byte EAP-TLS limit.
    ca_cert="$DIR/ca.crt"
    client_cert="$DIR/nacclient.crt"
    private_key="$DIR/nacclient.key"
    domain_match="radius.kathara.lab"

    phase1="tls_disable_tlsv1_0=1 tls_disable_tlsv1_1=1 tls_disable_tlsv1_2=1 tls_disable_tlsv1_3=0"

    eapol_flags=0
}
EOF
chmod 600 "$CONF"
umask 022
echo "== password/SQL credentials in config: $(grep -ciE 'password|nacstudent' "$CONF")"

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
    -f /tmp/wpa-eaptls.log \
    -dd

for i in $(seq 1 60); do
    wpa_cli -p /run/wpa_supplicant -i eth0 status 2>/dev/null | grep -q 'suppPortStatus=Authorized' && break
    sleep 1
done
for i in $(seq 1 30); do
    ip -4 addr show eth0 | grep -q 'inet ' && break
    sleep 1
done

wpa_cli -p /run/wpa_supplicant -i eth0 status
