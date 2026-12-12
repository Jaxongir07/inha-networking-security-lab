#!/bin/bash
# EAP-TLS with a client certificate (ML-DSA-87, TLS 1.3, ML-KEM-1024) on FreeRADIUS.
# nacclient authenticates with a certificate; no SQL username/password is used.
# Run INSIDE the radius machine:  bash /shared/cnsa2/radius-eaptls-setup.sh
#
# PKI layout (two ML-DSA-87 CAs):
#   Server CA  (ca.crt)         -> signs the RADIUS server certificate; trusted by nacclient
#   Client CA  (client-ca.crt)  -> signs the nacclient certificate;     trusted only by RADIUS
# Why two CAs: FreeRADIUS accepts at most 16384 bytes of TLS data from the supplicant. An
# ML-DSA-87 certificate is ~7.5 KB and its CertificateVerify ~4.6 KB. If the client's own CA were
# in its trust store, OpenSSL would append the 7.5 KB CA to the chain (19.6 KB total) and
# FreeRADIUS would reject it. With a Client CA unknown to nacclient only the leaf is sent (~12 KB).
set -e

FR=/etc/freeradius/3.0
CERTDIR=$FR/certs/cnsa2
EAP=$FR/mods-available/eap
SSLCNF=/etc/freeradius/cnsa2-openssl.cnf
CLIENT_CN=${CLIENT_CN:-nacclient.kathara.lab}
OUT=/shared/eaptls

# ---------- 1. server PKI + base CNSA 2.0 EAP config (idempotent) ----------
echo "== step 1: Server CA + server certificate (radius-cnsa2-setup.sh)"
bash /shared/cnsa2/radius-cnsa2-setup.sh >/tmp/radius-cnsa2-setup.out 2>&1 || { cat /tmp/radius-cnsa2-setup.out; exit 1; }
grep -E '^server.crt: OK' /tmp/radius-cnsa2-setup.out

# ---------- 2. Client CA + client certificate for nacclient ----------
echo "== step 2: Client CA + client certificate CN=$CLIENT_CN"
cd "$CERTDIR"
if [ ! -f client-ca.crt ]; then
    rm -f client.key client.csr client.crt client.ext client-ca.srl
    openssl genpkey -algorithm ML-DSA-87 -out client-ca.key
    openssl req -new -x509 -key client-ca.key -out client-ca.crt -days 365 \
        -subj "/CN=Kathara CNSA2 Client CA" \
        -addext "basicConstraints=critical,CA:TRUE" \
        -addext "keyUsage=critical,keyCertSign,cRLSign"
fi
if [ ! -f client.crt ]; then
    openssl genpkey -algorithm ML-DSA-87 -out client.key
    openssl req -new -key client.key -out client.csr -subj "/CN=$CLIENT_CN"
    cat > client.ext <<EOF
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature
extendedKeyUsage=clientAuth
subjectAltName=DNS:$CLIENT_CN
EOF
    openssl x509 -req -in client.csr -CA client-ca.crt -CAkey client-ca.key -CAcreateserial \
        -out client.crt -days 365 -extfile client.ext
fi
chmod 600 client.key client-ca.key
chmod 644 client-ca.crt client.crt
openssl verify -CAfile client-ca.crt -purpose sslclient client.crt
openssl x509 -in client.crt -noout -subject -issuer -dates | sed 's/^/   /'
openssl x509 -in client.crt -noout -ext extendedKeyUsage 2>/dev/null | sed 's/^/   /'
openssl x509 -in client.crt -noout -text | grep -E 'Signature Algorithm|Public Key Algorithm' | sort -u | sed 's/^/   /'
echo "   client cert DER bytes: $(openssl x509 -in client.crt -outform DER | wc -c)"

# deliver to nacclient via /shared (lab only): its certificate + key, and the SERVER CA to trust.
# The Client CA is deliberately NOT delivered.
mkdir -p "$OUT"
rm -f "$OUT/server.crt" "$OUT/client-ca.crt"
cp ca.crt "$OUT/ca.crt"
cp client.crt "$OUT/nacclient.crt"
cp client.key "$OUT/nacclient.key"
chmod 644 "$OUT/ca.crt" "$OUT/nacclient.crt"
chmod 600 "$OUT/nacclient.key"

# ---------- 3. EAP-TLS: certificate required, client CA as trust anchor ----------
echo "== step 3: EAP-TLS"
# $EAP already holds the CNSA 2.0 edits made by radius-cnsa2-setup.sh (from eap.backup)
sed -i -E '0,/^[[:space:]]*default_eap_type = [a-z0-9]+/ s//\tdefault_eap_type = tls/' "$EAP"
sed -i -E '/^\ttls-config tls-common \{/,/^\t\}/ {
  s|^([[:space:]]*)ca_file = .*|\1ca_file = ${certdir}/cnsa2/client-ca.crt|
  s|^([[:space:]]*)#[[:space:]]*check_cert_cn = .*|\1check_cert_cn = %{User-Name}|
}' "$EAP"
diff "$EAP.backup" "$EAP" | grep -E 'default_eap_type|check_cert_cn|private_key_file|certificate_file|ca_file|tls_m' | sed 's/^/   /'

echo "== freeradius -XC"
OPENSSL_CONF="$SSLCNF" freeradius -XC 2>&1 | tail -1

# ---------- 4. restart FreeRADIUS with debug ----------
pkill -x freeradius || true
sleep 1
OPENSSL_CONF="$SSLCNF" setsid nohup freeradius -X > /tmp/radius-eaptls-debug.log 2>&1 < /dev/null &
sleep 3
echo "== running:"
pgrep -af freeradius
