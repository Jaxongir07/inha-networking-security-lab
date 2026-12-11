# Technitium DNS Server plus the few tools Kathara startup scripts need
# (the upstream image has no `ip`). The upstream entrypoint is kept: the DNS
# server starts with the container and shared/dns/setup-zone.sh configures it.
ARG TECHNITIUM_TAG=15.6.2
FROM technitium/dns-server:${TECHNITIUM_TAG}

RUN apt-get update \
 && apt-get install -y --no-install-recommends iproute2 iputils-ping procps jq \
 && rm -rf /var/lib/apt/lists/*
