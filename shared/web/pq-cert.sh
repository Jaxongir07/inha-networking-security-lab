#!/bin/bash
# Create a post-quantum (ML-DSA-87) lab CA and web server certificate with the
# node's own OpenSSL (3.5 or newer). Run on the webserver node by scripts/pq-demo.sh.
set -eu
LAB_NODE=webserver
. /shared/lib/common.sh
umask 077

openssl list -signature-algorithms 2>/dev/null | grep -qi 'ML-DSA-87' \
    || lab_die "this OpenSSL ($(openssl version)) has no ML-DSA-87; Debian 13 provides 3.5"

D=/shared/pki/pq
mkdir -p "$D"
cd "$D"
openssl genpkey -algorithm ML-DSA-87 -out ca-mldsa87.key
openssl req -x509 -new -key ca-mldsa87.key -days 365 \
    -subj "/O=Kathara Lab/CN=Kathara Lab PQ Root CA" \
    -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign" \
    -out ca-mldsa87.crt
openssl genpkey -algorithm ML-DSA-87 -out web-mldsa87.key
openssl req -new -key web-mldsa87.key -subj "/O=Kathara Lab/CN=webserver.$LAB_DOMAIN" -out web-mldsa87.csr
printf 'basicConstraints=CA:FALSE\nkeyUsage=digitalSignature\nextendedKeyUsage=serverAuth\nsubjectAltName=DNS:webserver.%s,IP:%s\n' \
    "$LAB_DOMAIN" "$IP_WEB" > web-ext.cnf
openssl x509 -req -in web-mldsa87.csr -CA ca-mldsa87.crt -CAkey ca-mldsa87.key -CAcreateserial \
    -days 90 -extfile web-ext.cnf -out web-mldsa87.crt
rm -f web-mldsa87.csr web-ext.cnf
chmod 644 ca-mldsa87.crt web-mldsa87.crt
lab_log "created $D/ca-mldsa87.crt and web-mldsa87.crt (ML-DSA-87)"
