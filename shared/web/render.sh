#!/bin/bash
# Render the visit card and the nginx configuration, then start or reload nginx.
#
#   render.sh [standard|pq|cnsa2]     default: WEB_TLS_PROFILE from lab.env
#
#   standard  TLS 1.2 + 1.3, EC P-384 certificate from the lab CA
#   pq        TLS 1.3 only, hybrid X25519MLKEM768 key exchange, TLS_AES_256_GCM_SHA384
#   cnsa2     TLS 1.3 only, ML-KEM-1024 key exchange, ML-DSA-87 certificate,
#             TLS_AES_256_GCM_SHA384 (needs scripts/pq-demo.sh first)
#
# The profile change is temporary unless WEB_TLS_PROFILE is changed in lab.env.
set -u
LAB_NODE=webserver
. /shared/lib/common.sh

profile="${1:-$WEB_TLS_PROFILE}"
TLS_DIR=/etc/nginx/tls
SITE_DIR=/var/www/lab

[ -s /shared/pki/webserver.key ] || lab_die "web server certificate is missing; run scripts/init-secrets.sh on the host, then restart the lab"

cert=/shared/pki/webserver.crt
key=/shared/pki/webserver.key
case "$profile" in
    standard)
        tls_opts='ssl_protocols TLSv1.2 TLSv1.3;'
        ;;
    pq)
        tls_opts='ssl_protocols TLSv1.3;
        ssl_ecdh_curve X25519MLKEM768;
        ssl_conf_command Ciphersuites TLS_AES_256_GCM_SHA384;'
        ;;
    cnsa2)
        [ -s /shared/pki/pq/web-mldsa87.crt ] && [ -s /shared/pki/pq/web-mldsa87.key ] \
            || lab_die "ML-DSA-87 certificate not found: run scripts/pq-demo.sh first"
        cert=/shared/pki/pq/web-mldsa87.crt
        key=/shared/pki/pq/web-mldsa87.key
        tls_opts='ssl_protocols TLSv1.3;
        ssl_ecdh_curve MLKEM1024;
        ssl_conf_command Ciphersuites TLS_AES_256_GCM_SHA384;'
        ;;
    *) lab_die "unknown TLS profile '$profile' (use standard, pq or cnsa2)" ;;
esac

html_escape() { printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's/"/\&quot;/g'; }
sed_escape()  { printf '%s' "$1" | sed -e 's/[\\&|]/\\&/g'; }

mkdir -p "$SITE_DIR" "$TLS_DIR"
owner_initial="$(printf '%s' "$LAB_OWNER_NAME" | cut -c1 | tr '[:lower:]' '[:upper:]')"
sed -e "s|@LAB_NAME@|$(sed_escape "$(html_escape "$LAB_NAME")")|g" \
    -e "s|@OWNER_NAME@|$(sed_escape "$(html_escape "$LAB_OWNER_NAME")")|g" \
    -e "s|@OWNER_INITIAL@|$(sed_escape "$(html_escape "$owner_initial")")|g" \
    -e "s|@OWNER_URL@|$(sed_escape "$(html_escape "$LAB_OWNER_URL")")|g" \
    -e "s|@DOMAIN@|$(sed_escape "$(html_escape "$LAB_DOMAIN")")|g" \
    -e "s|@TLS_PROFILE@|$profile|g" \
    /shared/web/index.html.tpl > "$SITE_DIR/index.html"
chmod 644 "$SITE_DIR/index.html"

install -m 644 "$cert" "$TLS_DIR/server.crt"
install -m 600 "$key"  "$TLS_DIR/server.key"

cat > /etc/nginx/nginx.conf <<NGINX
user www-data;
worker_processes 1;
pid /run/nginx.pid;
error_log /var/log/nginx/error.log warn;

events { worker_connections 256; }

http {
    include /etc/nginx/mime.types;
    default_type application/octet-stream;
    access_log /var/log/nginx/access.log;
    server_tokens off;
    sendfile on;
    ssi on;

    server {
        listen 80 default_server;
        server_name webserver.$LAB_DOMAIN www.$LAB_DOMAIN _;
        root $SITE_DIR;
        index index.html;
        location / { try_files \$uri \$uri/ =404; }
        location = /healthz { access_log off; default_type text/plain; return 200 "ok\n"; }
    }

    server {
        listen 443 ssl default_server;
        server_name webserver.$LAB_DOMAIN www.$LAB_DOMAIN _;
        root $SITE_DIR;
        index index.html;
        ssl_certificate     $TLS_DIR/server.crt;
        ssl_certificate_key $TLS_DIR/server.key;
        $tls_opts
        ssl_session_tickets off;
        location / { try_files \$uri \$uri/ =404; }
        location = /healthz { access_log off; default_type text/plain; return 200 "ok\n"; }
    }
}
NGINX

nginx -t -q 2>/tmp/nginx-test.log || { cat /tmp/nginx-test.log; lab_die "nginx configuration test failed"; }
if [ -s /run/nginx.pid ] && kill -0 "$(cat /run/nginx.pid)" 2>/dev/null; then
    nginx -s reload
    lab_log "nginx reloaded (TLS profile: $profile)"
else
    nginx
    lab_log "nginx started on $IP_WEB:80 and :443 (TLS profile: $profile)"
fi
