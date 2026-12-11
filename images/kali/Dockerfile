# Kali Linux security-testing endpoint. A curated tool set instead of
# kali-linux-large keeps the image small; add packages here as needed.
# Use only against the lab's own systems.
FROM kalilinux/kali-rolling

ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
        nmap nikto sqlmap hydra hping3 netcat-openbsd \
        curl wget openssl ca-certificates \
        iproute2 iputils-ping traceroute tcpdump procps less \
        bind9-dnsutils \
 && rm -rf /var/lib/apt/lists/*
