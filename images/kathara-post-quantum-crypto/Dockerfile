FROM debian:13

RUN apt-get update && apt-get install -y \
    openssl \
    nginx \
    freeradius \
    freeradius-mysql \
    freeradius-utils \
    default-mysql-client \
    wpasupplicant \
    isc-dhcp-client \
    iproute2 \
    iputils-ping \
    net-tools \
    dnsutils \
    tcpdump \
    curl \
    nano \
    procps \
    psmisc \
    iptables \
    ca-certificates \
    && rm -rf /var/lib/apt/lists/*

CMD ["/bin/bash"]
