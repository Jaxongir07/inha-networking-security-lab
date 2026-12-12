# Kathara VLAN / 802.1X / IPS / Post-Quantum TLS Lab

A ten-node [Kathara](https://www.kathara.org/) laboratory for a networking-security course: VLAN segmentation,
IEEE 802.1X wired access control backed by a SQL user database, OpenWrt routing/firewall/DHCP, an inline Suricata IPS,
Technitium DNS, post-quantum TLS, and a local AI assistant that can inspect the lab.

Runs on Windows 11 + WSL2 (Kali) + Docker Engine + Kathara 3.8.

## Components

| Node | Role |
|------|------|
| `firewall` | OpenWrt: inter-VLAN routing, fw4 zones, NAT, DHCP for VLAN 40 (`dnsmasq`) |
| `switch` | Open vSwitch + `hostapd` (wired 802.1X authenticator) + `nac-gate.sh` |
| `suricata`, `evebox` | Inline IPS between switch and firewall, alert UI |
| `radius` | FreeRADIUS 3.2 with `rlm_sql` (MariaDB on the host, daloRADIUS schema) |
| `nacclient` | `wpa_supplicant` 802.1X supplicant, gets an address in VLAN 40 after authorization |
| `webserver` | nginx, TLS 1.3 with `X25519MLKEM768` |
| `usermachine`, `kali` | Client in VLAN 20 / attacker box |
| `dns` | Technitium DNS (`kathara.lab`) |

Networks: VLAN10 `10.34.10.0/24`, VLAN20 `10.34.20.0/24`, VLAN30 `10.34.30.0/24`, VLAN40 `10.34.40.0/24`
(DHCP `.100-.200`), RADIUS `10.34.50.0/24` (`radius` = `10.34.50.2`).

## Layout

```
lab.conf, *.startup         Kathara topology and per-node startup scripts
shared/                     mounted at /shared in every node
  openwrt-firewall.sh       OpenWrt routing, firewall, DHCP (applied by firewall-autostart.sh)
  hostapd-nac.conf, nac-gate.sh, nac-client-dhcp.sh, wpa_supplicant-wired.conf
  radius-sql/sql.example    FreeRADIUS SQL module template (copy to `sql`, set the password)
  cnsa2/                    CNSA 2.0 and EAP-TLS scripts, pcap analyzer
suricata/etc/suricata/rules/local.rules
images/                     Dockerfiles: nac-lab (switch), kathara-post-quantum-crypto (Debian 13, OpenSSL 3.5)
compose/                    MariaDB + daloRADIUS + phpMyAdmin for the RADIUS SQL database
ai-agent/, AGENTS.md        Local AI assistant: instructions, knowledge file, knowledge-base upload script
docs/NOTES-pqc-radius-sql.md  Manual steps and notes
check-lab.sh                Read-only readiness check (27 checks, waits and retries)
```

## Secrets are not in this repository

Create them locally (they are git-ignored):

| File | What to do |
|------|------------|
| `shared/radius-sql/sql` | `cp shared/radius-sql/sql.example shared/radius-sql/sql`, set `password` to the MariaDB password, `chmod 600` |
| `compose/.env` | `cp compose/.env.example compose/.env`, set strong passwords |
| `shared/wireguard-client.conf` | copy `.example`, add your own WireGuard keys (only if you use the WireGuard section of `openwrt-firewall.sh`) |
| `shared/wpa_supplicant-wired.conf` | replace `CHANGE_ME_NACSTUDENT_PASSWORD` with the password of the RADIUS SQL user |
| RADIUS shared secret | `radius.startup` and `shared/hostapd-nac.conf` contain the course placeholder `ReplaceWithStrongLabSecret2026`; change it in both |

## Quick start

```bash
# 1. images
docker build -t nac-lab images/nac-lab
docker build -t kathara-post-quantum-crypto images/kathara-post-quantum-crypto

# 2. SQL database for RADIUS (host side)
docker compose -f compose/compose.yaml --env-file compose/.env up -d
#    create the SQL user in `radcheck`, then place shared/radius-sql/sql (see above)

# 3. lab
kathara lclean && kathara lstart --noterminals
./check-lab.sh                       # waits up to 120 s (WAIT=0 disables)
```

`compose/compose.yaml` builds daloRADIUS from the upstream sources; clone them to `compose/daloradius-src`
first, or remove that service if you only need MariaDB.

## Authentication modes

The lab starts with **EAP-MD5** against the SQL user. Two stronger modes are provided as scripts that run after `lstart`:

```bash
# EAP-TTLS/PAP over TLS 1.3 (ML-KEM-1024, ML-DSA-87, TLS_AES_256_GCM_SHA384), SQL credentials inside the tunnel
kathara exec radius    "bash /shared/cnsa2/radius-cnsa2-setup.sh"
kathara exec nacclient "bash /shared/cnsa2/nacclient-cnsa2-start.sh"

# EAP-TLS: nacclient authenticates with a client certificate, no SQL credentials
kathara exec radius    "bash /shared/cnsa2/radius-eaptls-setup.sh"
kathara exec nacclient "bash /shared/cnsa2/nacclient-eaptls-start.sh"
```

Check on `nacclient`: `wpa_cli -p /run/wpa_supplicant -i eth0 status` shows the method, `eap_tls_version=TLSv1.3`,
`EAP TLS cipher=TLS_AES_256_GCM_SHA384` and `suppPortStatus=Authorized`.
`shared/cnsa2/analyze-pcap.py` parses a capture of the EAPOL/RADIUS traffic and prints the TLS key-share group.

Notes:
- These scripts demonstrate CNSA 2.0 target algorithms; they do **not** establish a formal compliance certification.
- The hostapd-to-RADIUS leg (RADIUS/UDP with a shared secret) is not covered by the TLS tunnel; RadSec would be needed.
- EAP-TLS uses two CAs (server CA and client CA) because FreeRADIUS rejects EAP-TLS data above 16384 bytes and an
  ML-DSA-87 leaf plus CertificateVerify is already about 12 KB. See `docs/NOTES-pqc-radius-sql.md`.
- `kathara lclean` removes container state (CNSA 2.0 / EAP-TLS configuration and Technitium DNS records); rerun the scripts.

## AI assistant

`AGENTS.md` holds the operating rules for the assistant (read-only by default, approval for changes, credential
protection). `ai-agent/kathara-lab-kb.md` is the lab knowledge file and `ai-agent/upload-kb.sh` loads documentation
folders into Open WebUI knowledge bases through its API (key taken from `OWUI_API_KEY`).
