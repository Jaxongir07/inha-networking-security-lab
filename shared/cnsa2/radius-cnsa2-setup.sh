#!/bin/bash
# CNSA 2.0: ML-DSA-87 PKI + EAP-TTLS (TLS 1.3, ML-KEM-1024, AES-256-GCM-SHA384) on FreeRADIUS.
# Run INSIDE the radius machine:  bash /shared/cnsa2/radius-cnsa2-setup.sh
set -e

FR=/etc/freeradius/3.0
CERTDIR=$FR/certs/cnsa2
EAP=$FR/mods-available/eap
SSLCNF=/etc/freeradius/cnsa2-openssl.cnf

# ---------- 1. PKI (ML-DSA-87) ----------
mkdir -p "$CERTDIR"
cd "$CERTDIR"

if [ ! -f server.crt ]; then
    openssl genpkey -algorithm ML-DSA-87 -out ca.key

    openssl req -new -x509 \
        -key ca.key \
        -out ca.crt \
        -days 365 \
        -subj "/CN=Kathara CNSA2 CA" \
        -addext "basicConstraints=critical,CA:TRUE" \
        -addext "keyUsage=critical,keyCertSign,cRLSign"

    openssl genpkey -algorithm ML-DSA-87 -out server.key

    openssl req -new \
        -key server.key \
        -out server.csr \
        -subj "/CN=radius.kathara.lab"

    cat > server.ext <<'EOF'
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature
extendedKeyUsage=serverAuth
subjectAltName=DNS:radius.kathara.lab,IP:10.34.50.2
EOF

    openssl x509 -req \
        -in server.csr \
        -CA ca.crt \
        -CAkey ca.key \
        -CAcreateserial \
        -out server.crt \
        -days 365 \
        -extfile server.ext
fi

chown root:freerad server.key
chmod 640 server.key
chmod 600 ca.key
chmod 644 ca.crt server.crt

echo "== verify certificate"
openssl verify -CAfile ca.crt server.crt
openssl x509 -in server.crt -noout -text | grep -E 'Signature Algorithm|Public Key Algorithm'

# CA certificate (public) for nacclient
cp ca.crt /shared/radius-cnsa2-ca.crt

# ---------- 2. EAP: TTLS over TLS 1.3 ----------
[ -f "$EAP.backup" ] || cp "$EAP" "$EAP.backup"
cp "$EAP.backup" "$EAP"            # always edit from the pristine copy (idempotent)

# top-level default EAP type (first occurrence only)
sed -i -E '0,/^[[:space:]]*default_eap_type = [a-z0-9]+/ s//\tdefault_eap_type = ttls/' "$EAP"

# tls-config tls-common
sed -i -E '/^\ttls-config tls-common \{/,/^\t\}/ {
  s|^([[:space:]]*)private_key_password = .*|\1#private_key_password = whatever|
  s|^([[:space:]]*)private_key_file = .*|\1private_key_file = ${certdir}/cnsa2/server.key|
  s|^([[:space:]]*)certificate_file = .*|\1certificate_file = ${certdir}/cnsa2/server.crt|
  s|^([[:space:]]*)ca_file = .*|\1ca_file = ${certdir}/cnsa2/ca.crt|
  s|^([[:space:]]*)tls_min_version = .*|\1tls_min_version = "1.3"|
  s|^([[:space:]]*)tls_max_version = .*|\1tls_max_version = "1.3"|
  s|^([[:space:]]*)#?[[:space:]]*fragment_size = .*|\1fragment_size = 1024|
}' "$EAP"

# ttls
sed -i -E '/^\tttls \{/,/^\t\}/ {
  s|^([[:space:]]*)default_eap_type = .*|\1default_eap_type = md5|
  s|^([[:space:]]*)#?[[:space:]]*copy_request_to_tunnel = .*|\1copy_request_to_tunnel = no|
  s|^([[:space:]]*)#?[[:space:]]*use_tunneled_reply = .*|\1use_tunneled_reply = yes|
  s|^([[:space:]]*)#?[[:space:]]*virtual_server = .*|\1virtual_server = "inner-tunnel"|
}' "$EAP"

echo "== EAP changes vs backup"
diff "$EAP.backup" "$EAP" || true

# ---------- 3. OpenSSL policy for FreeRADIUS (CNSA 2.0) ----------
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

echo "== freeradius -XC"
OPENSSL_CONF="$SSLCNF" freeradius -XC 2>&1 | tail -3

# ---------- 4. restart FreeRADIUS with debug ----------
pkill -x freeradius || true
sleep 1
OPENSSL_CONF="$SSLCNF" setsid nohup freeradius -X > /tmp/radius-cnsa2-debug.log 2>&1 < /dev/null &
sleep 3
echo "== running:"
pgrep -af freeradius
