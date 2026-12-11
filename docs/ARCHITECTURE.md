# Architecture and design decisions

How the lab is put together and why. Everything here is generated or enforced by files in this repository; when this
document and a running node disagree, the running node is right (and `scripts/verify-lab.sh` will usually show it).

## 1. Startup model

Kathara starts every node from `lab.conf`, then runs `shared.startup` (none here), `<node>.startup`, and finally `exec` lines.

- The lab directory is **copied** to `/hostlab` in each container; only `shared/` is **mounted** (read-write) at `/shared`.
  All logic therefore lives in `shared/` and is shared live: edit a script on the host and the nodes see it immediately.
- Kathara runs each startup file with `set -x` in front, under the node's `shell`, and writes it to `/var/log/startup.log`. Startup
  files stay short and call scripts that are **executed, not sourced**, so secrets handled there never reach the trace.
- Parameters live in `shared/lab.env` (every value overridable from the environment). Passwords and keys do not.
- Collision-domain names in `lab.conf` must be alphanumeric (a Kathara rule): `trunksw`, `linkweb`, ...
- Interface numbers in `lab.conf` are part of the design: the switch's `eth5` is the 802.1X port, `eth6` the RADIUS link, and so on.
  A node's `bridged` (Docker bridge) interface is always its last one.
- Kathara turns on IP forwarding on every node; the switch and radius nodes turn it off again with a per-node `sysctl`.
  Only the firewall routes.

## 2. Switch: Open vSwitch and the 802.1X port

`shared/switch/init.sh` builds bridge `br0` with `fail_mode=secure` (no flows, no forwarding):

| Port | Role |
|------|------|
| eth0 | trunk 10,20,30,40 towards Suricata and the firewall |
| eth1, eth2 | access VLAN 10: webserver, dns |
| eth3 | access VLAN 20: usermachine |
| eth4 | access VLAN 30: kali |
| nac-ovs | access VLAN 40, the veth end that stands in for the NAC port |
| eth5 | not an OVS port: member of the Linux bridge `br-nac`, facing nacclient |
| eth6 | not an OVS port: `10.34.50.1/24`, the link to FreeRADIUS |

**Why `br-nac`?** hostapd must see the client's EAPOL frames (link-local destination `01:80:c2:00:00:03`). A port owned by Open vSwitch does not
hand them up to a user-space daemon, but a Linux bridge passes them to the bridge's ports, so hostapd listens on `eth5` while a veth pair
(`nac-br` in `br-nac` <-> `nac-ovs` in `br0`) carries the client's real traffic into VLAN 40.

**Gating.** hostapd (wired driver, `use_pae_group_addr`) authenticates against FreeRADIUS and runs `shared/switch/nac-event.sh` (through
`hostapd_cli -a`) on every `AP-STA-CONNECTED` / `AP-STA-DISCONNECTED`:

```
client                     hostapd              FreeRADIUS             nac-event.sh / Open vSwitch
  | EAPOL-Start ----------->|                      |                       (port closed: priority-200 drop, NO_FLOOD)
  | EAP identity ---------->| Access-Request ----->| SQL lookup (radcheck)
  |<-------- EAP challenge -|<---- Access-Challenge|
  | EAP response ---------->| Access-Request ----->|
  |<---------- EAP-Success -|<------ Access-Accept-|
  |                         |-- AP-STA-CONNECTED ------------------------>| add flow  priority=300,in_port=nac-ovs,dl_src=<MAC>  NORMAL
  | DHCP (VLAN 40) ----------------------------------------------------->| flood on, MAC learning flushed
```

Flows carry the cookie prefix `0x4e41`: `0x4e410000` for the base flows (priority 0 drop, 100 NORMAL, 200 drop for the NAC port),
`0x4e410001` for per-client permits (priority 300). Deleting by cookie never touches anything else. The script validates the MAC
address before it reaches `ovs-ofctl`, and logs to `shared/logs/switch/nac.log`.
The details for troubleshooting are in `ai-agent/knowledge/open-vswitch.md`.

**Datapath.** `OVS_DATAPATH=auto` uses the kernel module when the Docker host has it, otherwise the userspace datapath
(`netdev`), which needs `/dev/net/tun` (the script creates the device node inside the container if it is missing).
The script verifies with `ovs-appctl dpif/show` that the bridge really came up, and stops with an explanation if not.

## 3. Authentication: FreeRADIUS and SQL

`shared/radius/init.sh` generates a complete, minimal FreeRADIUS configuration under `/etc/freeradius/lab`
(not the distribution's tree) from `lab.env` and the secrets, then starts `supervise.sh`.

- **Clients:** only the switch (`10.34.50.1`) with the shared secret from `shared/secrets/radius-shared-secret`.
- **SQL:** the `sql` module reads the user table `radcheck` in database `radius` at `DB_HOST` (default: the gateway of the radius
  node's Docker-bridge interface, normally `172.17.0.1`). The `radius` SQL account has `SELECT` only; `radadmin` administers.
- **EAP:** `NAC_EAP=md5` generates only EAP-MD5; `ttls-pap` generates only EAP-TTLS with an inner PAP check against SQL, using
  the server certificate from the lab CA (the supplicant verifies it with `domain_suffix_match`). Only one method is enabled at a time.
- **Logging:** one line per accept/reject in `/var/log/freeradius/radius.log`. Attempted passwords are never logged and the
  `radpostauth` table is not used (the stock query would store them).
- **Supervisor:** waits until the database answers, runs `freeradius -C` (a config check that connects to the database), then
  `freeradius -f`, restarting it if it exits. A database started later than the lab therefore still works.

`compose/` runs MariaDB (published on `172.17.0.1:3306` only), phpMyAdmin (`127.0.0.1:8083`) and optionally daloRADIUS (`127.0.0.1:8084`).
`compose/initdb/` creates the FreeRADIUS schema on the first start. `compose/seed-users.sh` creates the accounts from the secret files and seeds the
test user (idempotent); `scripts/db-up.sh` runs it with `docker exec` as root, because the image's own init hooks run as the unprivileged `mysql` user
and cannot read the mode-600 secret files. daloRADIUS (optional, `--daloradius`) is built from the upstream repository and is untested here.

## 4. Router and firewall: OpenWrt

`shared/firewall/configure.sh` runs on the OpenWrt node after procd has booted, and rewrites `/etc/config/{network,dhcp,firewall}`
(originals are kept as `*.pre-lab`):

- **network:** one `8021q` device and static interface per VLAN on `eth0` (`vlan10`..`vlan40`, gateways `.1`), and the WAN address
  that Docker gave the bridged interface.
- **dhcp:** dnsmasq with DNS switched off (`port 0`), DHCP only on `vlan40`, pool `.100`-`.200`, handing out the Technitium server
  and the domain `kathara.lab`.
- **firewall:** zones `srv usr sec nac wan` with default REJECT, explicit forwardings and rules (see the policy table in the README),
  NAT masquerade on `wan`, and two port redirects (80 and 443) to the web server.

The stock `openwrt/rootfs` image starts a bare shell, so `images/openwrt` makes procd the init process, creates `/tmp/log` before
Kathara's startup wrapper needs it, removes the `ujail` request that a container cannot satisfy (`pivot_root`), and does not start
services the lab does not use (odhcpd, ntpd, dropbear, uhttpd, cron).
For tests on a Docker host without 802.1Q, `FW_DEV_SRV|USR|SEC|NAC` give each VLAN its own NIC instead of a tagged sub-interface
(`FW_WAN_IF` names the WAN NIC); `lab.conf` does not use them.

## 5. Inline IPS: Suricata

`shared/suricata/init.sh` puts Suricata between the switch and the firewall: `af-packet` on `eth0` and `eth1` with `copy-mode: ips`
makes it a transparent bridge that can drop packets (hardware offloads are switched off so it never has to forward over-size frames).
It is **fail-closed**: if Suricata stops, traffic between switch and firewall stops. Rules are in `shared/suricata/rules/lab.rules`
(SIDs 9100001-9100005: ICMP visibility, sqlmap and Nmap Scripting Engine user agents, `../` in a URI, a SYN burst threshold);
events go to `shared/logs/suricata/eve.json`, which EveBox reads. Reload rules without a restart: `suricatasc -c ruleset-reload-nonblocking`.

## 6. Names: Technitium DNS

`images/dns` adds a few tools to the official Technitium image. The admin account is created on first start from
`shared/secrets/dns-admin-password` (passed as a file, `DNS_SERVER_ADMIN_PASSWORD_FILE`). `shared/dns/setup-zone.sh` then uses the HTTP API,
sending the password and session token from files (never on a command line), to create the zone `kathara.lab` with A records (with PTR),
and `www` as a CNAME. It is idempotent.

## 7. Web server and TLS profiles

`shared/web/render.sh` writes the visit card (`index.html.tpl`, shows the owner from `lab.env` and the TLS parameters negotiated for
the visitor, via nginx SSI) and `nginx.conf` for one of three profiles:

| Profile | Protocols | Key exchange | Certificate |
|---------|-----------|--------------|-------------|
| `standard` (default) | TLS 1.2, 1.3 | OpenSSL defaults (hybrid X25519MLKEM768 first on OpenSSL 3.5) | EC P-384 from the lab CA |
| `pq` | TLS 1.3 | X25519MLKEM768 only, `TLS_AES_256_GCM_SHA384` | EC P-384 from the lab CA |
| `cnsa2` | TLS 1.3 | ML-KEM-1024 only, `TLS_AES_256_GCM_SHA384` | ML-DSA-87 from a separate PQ lab CA (`shared/pki/pq`) |

`scripts/pq-demo.sh` switches profiles and probes from `usermachine`, so the handshake crosses the firewall and the IPS. These profiles
demonstrate post-quantum-capable algorithms that match the CNSA 2.0 target algorithms; they are not a compliance certification.

## 8. Secrets and certificates

`scripts/init-secrets.sh` (idempotent; `--force` regenerates) creates in git-ignored directories: the RADIUS shared secret, the SQL passwords,
the 802.1X test user's password and the Technitium and EveBox admin passwords (`shared/secrets`, mode 600), and a lab CA with EC P-384 / SHA-384
certificates for `radius` and `webserver` (`shared/pki`). Rules the scripts follow: secrets are passed by file name, helper scripts that handle them are
executed rather than sourced, configuration files holding them are mode 0600/0640, and logs never contain them.
Limits: every container can read `/hostlab`, EAP-MD5 needs a clear-text password in SQL, and EveBox accepts the admin password only as a command-line
argument (visible inside the `evebox` container for the moment `evebox config users add` runs).

## 9. Persistent versus temporary

| Change | Survives `kathara lclean` + `lstart`? |
|--------|----------------------------------------|
| Files in the repository (`lab.conf`, `*.startup`, `shared/`, `images/`) | yes |
| `shared/secrets`, `shared/pki`, `shared/logs` | yes (on the host, git-ignored) |
| SQL users in MariaDB | yes (Docker volume `kathara-radius-db_db-data`, until you remove it) |
| Anything done inside a running node (OVS flows, `uci` edits, `pq-demo.sh` profiles, Technitium changes outside the zone script) | no |
| `ovs-vsctl`/`ovs-ofctl` changes | no (OVSDB and flows live in the container) |

## 10. Changing the design

- Addresses, VLAN ids, DHCP pool, EAP method, datapath, web profile: `shared/lab.env`. Keep `AGENTS.md` in step, or the assistant will report the difference.
- Adding a node: a `lab.conf` entry, a `<node>.startup`, and (for a new VLAN host) an A record in `shared/dns/setup-zone.sh`,
  a switch port in `shared/switch/init.sh`, and zone rules in `shared/firewall/configure.sh`.
- The switch, the firewall and the IPS identify interfaces by their number in `lab.conf`; reorder lines there only together with those scripts.
