FROM kathara/base
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
    openvswitch-switch openvswitch-common \
    hostapd freeradius freeradius-utils \
    wpasupplicant isc-dhcp-client \
    tcpdump iproute2 procps iputils-ping \
 && rm -rf /var/lib/apt/lists/*
