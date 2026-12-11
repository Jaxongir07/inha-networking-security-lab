# Kathara Networking & Security Lab

A ten-node [Kathara](https://www.kathara.org/) laboratory for networking and security coursework: VLAN segmentation,
IEEE 802.1X port-based access control backed by a SQL user database, routing/NAT/DHCP on OpenWrt, an inline intrusion
prevention system, DNS, TLS (including post-quantum key exchange) and a local AI assistant that can inspect the lab.

| Area | What the lab shows | Software |
|------|--------------------|----------|
| Switching | VLANs 10/20/30/40, trunk and access ports, OpenFlow port gating | Open vSwitch |
| Network access control | wired 802.1X: EAP-MD5 or EAP-TTLS/PAP, per-client port authorization | hostapd, wpa_supplicant, FreeRADIUS |
| Identity store | RADIUS users in SQL | MariaDB, phpMyAdmin, daloRADIUS (optional) |
| Routing and policy | inter-VLAN routing, zone firewall, NAT, published web port, DHCP for VLAN 40 | OpenWrt (fw4/nftables, dnsmasq) |
| IPS | inline prevention between switch and firewall, alerts in a web UI | Suricata (AF_PACKET, IPS mode), EveBox |
| Name service | authoritative zone `kathara.lab` with A, PTR and CNAME records | Technitium DNS |
| Web and TLS | HTTP/HTTPS site, TLS 1.3, X25519MLKEM768, ML-KEM-1024, ML-DSA-87 | nginx, OpenSSL 3.5+ |
| Security testing | an attacker box inside its own VLAN | Kali Linux |
| Operations | read-only health check, host check, local AI assistant | `scripts/`, `ai-agent/` |

## Topology

```
                         Docker bridge (WAN, NAT, published ports 8080/8443)
                                       |
                                  [ firewall ]  OpenWrt: routing, fw4 zones, NAT, DHCP (VLAN 40)
                                       |  trunk 10,20,30,40 (802.1Q)
                                  [ suricata ]  inline IPS, no IP address
                                       |  trunk
                                  [  switch  ]  Open vSwitch br0 + hostapd (802.1X authenticator)
        +---------+---------+--------+--------+----------+
        |         |         |        |        |          |
   [webserver] [ dns ] [usermachine] [kali] [nacclient]  [radius]
     VLAN 10   VLAN 10   VLAN 20    VLAN 30  802.1X ->   10.34.50.0/24 (+ Docker bridge to the SQL server)
                                              VLAN 40

   [evebox]  reads Suricata's eve.json from shared/logs/suricata (web UI on port 5636)
```

Every inter-VLAN packet travels switch -> Suricata -> firewall -> Suricata -> switch, so the IPS sees all routed traffic.

## Addressing

| VLAN / network | Purpose | Subnet | Gateway | Hosts |
|----------------|---------|--------|---------|-------|
| 10 | servers | 10.34.10.0/24 | 10.34.10.1 | webserver `.2`, dns `.53` |
| 20 | users | 10.34.20.0/24 | 10.34.20.1 | usermachine `.2` |
| 30 | security testing | 10.34.30.0/24 | 10.34.30.1 | kali `.2` |
| 40 | authenticated clients | 10.34.40.0/24 | 10.34.40.1 | nacclient (DHCP `.100`-`.200`) |
| RADIUS link | switch <-> radius | 10.34.50.0/24 | none | switch `.1`, radius `.2` |
| SQL backend | MariaDB on the Docker host | 172.17.0.1:3306 | | verify with `scripts/check-prereqs.sh` |

All values are parameters in [`shared/lab.env`](shared/lab.env). Names resolve in the zone `kathara.lab`
(`webserver`, `dns`, `usermachine`, `kali`, `radius`, `switch`, `firewall`, `www`).

### Firewall policy (zones: srv = VLAN 10, usr = 20, sec = 30, nac = 40, wan = Docker bridge)

| From | To | Allowed |
|------|----|---------|
| usr, nac | srv | web server TCP 80/443, DNS server port 53, ping |
| usr, nac | wan | everything (source NAT) |
| sec (Kali) | srv, usr, nac | everything |
| sec | wan | nothing |
| srv | anything | nothing, except the DNS server to the internet on port 53 |
| wan | srv | published HTTP and HTTPS, forwarded to the web server |
| any zone | firewall itself | ping (rate limited); DHCP from nac; everything else rejected |

## Quick start (Linux or WSL2)

Needs Docker Engine, Kathara 3.x, `openssl`, `curl` and the Docker Compose plugin.
The Docker host kernel needs 802.1Q VLAN support (`scripts/check-prereqs.sh` tells you).

```bash
git clone https://github.com/Jaxongir07/inha-networking-security-lab.git
cd inha-networking-security-lab

scripts/check-prereqs.sh      # 1. read-only check of the host
scripts/init-secrets.sh       # 2. passwords, RADIUS secret, lab CA and certificates -> shared/secrets, shared/pki (git-ignored)
scripts/build-images.sh       # 3. images ns-lab/openwrt, node, dns, kali (a few minutes)
scripts/db-up.sh              # 4. MariaDB + phpMyAdmin on the Docker host (add --daloradius for daloRADIUS)
kathara lstart --noterminals  # 5. start the lab
VERIFY_WAIT=120 scripts/verify-lab.sh   # 6. wait for it to settle and check every node (read-only)
kathara connect usermachine   #    open a shell in a node
kathara lclean                #    stop the lab
```

Where to look:

| What | Where |
|------|-------|
| Web site (through the firewall's port forward) | http://127.0.0.1:8080 and https://127.0.0.1:8443 (certificate from the lab CA: `shared/pki/ca.crt`) |
| Suricata events | EveBox, http://127.0.0.1:5636, user `admin`, password in `shared/secrets/evebox-admin-password` |
| RADIUS users | phpMyAdmin, http://127.0.0.1:8083 (daloRADIUS, if started: http://127.0.0.1:8084) |
| Logs of the lab | `shared/logs/` (`suricata/eve.json`, `switch/nac.log`) |

The passwords are generated on your machine and never stored in Git. Read one only when you need it:
`cat shared/secrets/nac-user-password`.

## Things to try

```bash
# 802.1X: close and re-open the port of the NAC client (watch shared/logs/switch/nac.log on the host)
kathara exec -d . nacclient "/shared/nac/nac-auth.sh status"
kathara exec -d . nacclient "/shared/nac/nac-auth.sh logoff"     # switch removes the client's flow, traffic stops
kathara exec -d . nacclient "/shared/nac/nac-auth.sh logon"      # authenticates again, new DHCP lease

# DNS and web from another VLAN
kathara exec -d . usermachine "dig +short webserver.kathara.lab"
kathara exec -d . usermachine "curl -s -o /dev/null -w '%{http_code}\n' http://webserver.kathara.lab/"

# IPS: a request that looks like sqlmap is dropped inline (curl prints 000), and shows up as "blocked" in EveBox
kathara exec -d . usermachine "curl -m 5 -s -o /dev/null -w '%{http_code}\n' -A sqlmap http://webserver.kathara.lab/"

# Post-quantum TLS (temporary; a lab restart returns to the default profile)
scripts/pq-demo.sh status
scripts/pq-demo.sh pq         # TLS 1.3, X25519MLKEM768, TLS_AES_256_GCM_SHA384; a classical-only client is refused
scripts/pq-demo.sh cnsa2      # ML-KEM-1024 key exchange, ML-DSA-87 certificate
scripts/pq-demo.sh standard
```

Switching the 802.1X method: set `NAC_EAP` in `shared/lab.env` to `md5` (EAP-MD5, default) or `ttls-pap`
(EAP-TTLS with inner PAP; the supplicant checks the RADIUS server certificate against the lab CA), then `kathara lclean`
and `kathara lstart` again. FreeRADIUS and the supplicant must use the same method, otherwise the client is rejected.
The Suricata rules are in `shared/suricata/rules/lab.rules` (SIDs 9100001-9100005); reload them without a restart with
`kathara exec -d . suricata "suricatasc -c ruleset-reload-nonblocking"`.

## AI Kathara (local AI assistant)

`ai-agent/` contains everything for a local assistant that manages the lab: Open WebUI + Ollama + Open Terminal,
the operational instructions (system prompt), a knowledge base about Open vSwitch and smoke-test prompts.
`AGENTS.md` describes the lab for agents. See [`ai-agent/README.md`](ai-agent/README.md).

Check the agent's terminal without any model (lab started, Open Terminal running):

```bash
ai-agent/scripts/smoke-test.sh   # API answers, 401 without the key, pwd = lab root
ai-agent/scripts/demo-lab.sh     # real read-only lab inspection executed through the same API
```

## Security notes

- **Secrets stay local.** `scripts/init-secrets.sh` writes them to `shared/secrets/` (mode 700/600) and `shared/pki/`;
  both directories are git-ignored. Do not commit them and do not reuse real credentials in this lab.
- **Every container can read the lab directory.** Kathara copies the whole directory (including `shared/secrets`) to `/hostlab` in each
  node and mounts `shared/` at `/shared`. The lab separates secrets from configuration files and keeps them off command lines, but it
  cannot isolate one node's secret from another node. It is a teaching lab, not a hardened environment.
- **EAP-MD5 needs the clear-text password** in the SQL table (`Cleartext-Password` for the test user). That is a limitation of the method,
  which is one reason to also try EAP-TTLS/PAP.
- **Published ports listen on all host interfaces.** Kathara's `port` option does not bind to loopback. The web site (8080, 8443) is meant to be
  reachable; EveBox (5636) requires a login. On an untrusted network, restrict these ports with the host firewall, or remove the `port=` lines
  from `lab.conf`. MariaDB listens only on the Docker bridge address (`DB_BIND`), phpMyAdmin and daloRADIUS only on `127.0.0.1`.
- **Kali is for this lab only.** Use it only against the lab's own addresses.

## Verification status

The lab was built and tested in a sandbox (Kathara 3.9, Docker 29, Open vSwitch 3.7.1, Suricata 8.0, FreeRADIUS 3.2, OpenWrt 25.12,
Technitium 15.6, OpenSSL 3.5). The details, including what could **not** be tested there, are in
[`docs/VERIFICATION.md`](docs/VERIFICATION.md). The most important gaps: the node image was tested on an Ubuntu 26.04 base, not on Debian 13;
the Kali image and the official MariaDB/phpMyAdmin/daloRADIUS containers were not run; and the sandbox kernel has no 802.1Q, so the
VLAN-tagged trunk was not exercised on the real OpenWrt node. Read that file before relying on any of these.

## Repository layout

```
lab.conf, *.startup      Kathara topology and one startup script per node
shared/                  mounted at /shared in every node: lab.env, lib/, per-node scripts (switch, radius, nac, web, dns, suricata, evebox, firewall)
images/                  Dockerfiles: openwrt, node (Debian), dns (Technitium), kali
compose/                 MariaDB + phpMyAdmin (+ daloRADIUS) for the Docker host, schema and seed
scripts/                 host-side helpers: check-prereqs, init-secrets, build-images, db-up, db-seed-user, verify-lab, pq-demo
docs/                    ARCHITECTURE.md (design decisions), VERIFICATION.md (test results and gaps)
ai-agent/, AGENTS.md     local AI assistant: setup scripts, instructions, knowledge base, prompts
```
