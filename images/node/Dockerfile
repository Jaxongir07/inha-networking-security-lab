# General-purpose lab node image: switch, radius, nacclient, webserver,
# usermachine, suricata and evebox all run from this one image so that every node
# has the same diagnostic tools.
#
# BASE_IMAGE defaults to Debian 13 (trixie), which provides OpenSSL 3.5 with
# ML-KEM / ML-DSA support for the optional post-quantum exercise.
ARG BASE_IMAGE=debian:trixie
ARG EVEBOX_TAG=0.32.0

FROM jasonish/evebox:${EVEBOX_TAG} AS evebox

FROM ${BASE_IMAGE}
ENV DEBIAN_FRONTEND=noninteractive

# Never start daemons from package post-install scripts; the lab starts them.
RUN printf '#!/bin/sh\nexit 101\n' > /usr/sbin/policy-rc.d && chmod 755 /usr/sbin/policy-rc.d \
 && apt-get update \
 && apt-get install -y --no-install-recommends \
        openvswitch-switch hostapd wpasupplicant \
        freeradius freeradius-mysql freeradius-utils mariadb-client \
        nginx suricata busybox \
        openssl ca-certificates curl jq \
        iproute2 iputils-ping traceroute ethtool kmod tcpdump netcat-openbsd \
        bind9-dnsutils procps less \
 && rm -rf /var/lib/apt/lists/*

# EveBox ships as a statically linked binary; take it from the upstream image.
COPY --from=evebox /bin/evebox /usr/local/bin/evebox
