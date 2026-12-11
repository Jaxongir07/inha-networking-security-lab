# Kathara Networking and Cybersecurity Laboratory

## Laboratory environment

- Host operating system: Windows 11
- Linux environment: WSL2 Ubuntu
- Container engine: Docker Engine
- Network emulator: Kathara
- Laboratory directory: ~/kathara_labs/kathara_DHCP_802.1X_DNS

## Laboratory components

### firewall

OpenWRT-based firewall and router responsible for inter-VLAN routing, firewall policies, NAT and DHCP.

### switch

Open vSwitch-based switching infrastructure responsible for VLAN segmentation, access ports, trunk ports and IEEE 802.1X network access control.

Uses hostapd as the wired IEEE 802.1X authenticator.

### radius

FreeRADIUS authentication server.

Previously verified IP address: 10.34.50.2.

Uses an external SQL database for user authentication.

Supports EAP-MD5 and EAP-TTLS/PAP, depending on the active laboratory configuration.

### nacclient

Debian-based IEEE 802.1X endpoint using wpa_supplicant.

Receives an IP address from VLAN40 after successful authentication and network port authorization.

### webserver

Debian-based Nginx webserver.

Previously verified IP address: 10.34.10.2.

Supports HTTP and HTTPS, depending on the active configuration.

### usermachine

Debian-based user endpoint.

Previously verified IP address: 10.34.20.2.

### kali

Kali Linux security testing and network diagnostics endpoint.

Security testing is restricted to authorized laboratory systems.

### suricata

Inline Intrusion Prevention System responsible for inspecting network traffic and applying configured security rules.

### evebox

Security event monitoring platform responsible for presenting Suricata events and alerts.

### dns

Technitium DNS Server.

Previously verified IP address: 10.34.10.53.

Provides local DNS resolution for the kathara.lab domain.

## Supporting services

### MySQL / MariaDB

Provides persistent SQL-based authentication for FreeRADIUS.

Previously verified database address: 172.17.0.1.

Database name: radius.

The radcheck table contains user authentication records.

The exact database engine and address must be verified against the running deployment.

### daloRADIUS

Provides a web interface for managing RADIUS users and authentication-related records.

### phpMyAdmin

Provides a web interface for SQL database administration.

## Network segmentation

- VLAN10: 10.34.10.0/24
- VLAN20: 10.34.20.0/24
- VLAN30: 10.34.30.0/24
- VLAN40: 10.34.40.0/24
- RADIUS network: 10.34.50.0/24

VLAN40 gateway: 10.34.40.1.

VLAN40 DHCP range previously configured: 10.34.40.100–10.34.40.200.

## Cryptographic capabilities

Debian 13-based images provide modern OpenSSL support.

Previously demonstrated configurations include:

- TLS 1.3
- X25519MLKEM768 hybrid key establishment
- ML-KEM-1024 post-quantum key establishment
- ML-DSA-87 digital signatures
- TLS_AES_256_GCM_SHA384
- EAP-TTLS/PAP with SQL authentication

These configurations demonstrate post-quantum cryptographic capabilities and CNSA 2.0 target algorithms. They do not establish formal compliance certification.

## Persistence

Kathara startup files and the shared directory contain persistent laboratory configuration.

Changes performed only inside running containers may be lost after laboratory recreation.

SQL-based FreeRADIUS authentication is persistent.

The post-quantum TLS exercise was previously implemented as a temporary configuration.

## Verification requirements

This document describes the previously established laboratory architecture.

Before performing any operation, verify the actual topology, running containers, interface names, software versions and active configurations.

Never assume that a previously documented configuration is currently active.
