# Verification record

What was tested, where, and what was **not**. Read the second half before relying on the lab.

Date of the last full run: 2026-12-11.

## Test environment

A Linux sandbox, not the course machine (Windows 11 + WSL2 Ubuntu).

| Item | Version / note |
|------|----------------|
| Kernel / Docker | Linux 6.18.44, Docker 29.9.3 |
| Kathara | 3.9.0, run from source with a sandbox-only patch that skips IPv6 `sysctl`s (the sandbox kernel has no IPv6) |
| Node image | **Ubuntu 26.04** (`BASE_IMAGE=ubuntu:26.04`), because `deb.debian.org` was not reachable |
| In that image | Open vSwitch 3.7.1, hostapd and wpa_supplicant 2.11, FreeRADIUS 3.2.8, Suricata 8.0.3, nginx 1.28.3, OpenSSL 3.5.5, EveBox 0.32.0 |
| OpenWrt | 25.12.6 (`openwrt/rootfs:x86-64-25.12.6`), nftables 1.1.6 |
| DNS | Technitium 15.6.2 (Ubuntu 24.04 based official image) |
| SQL | official `mariadb:11.4` (11.4.14) and `phpmyadmin:5.2` from Docker Hub, started with `scripts/db-up.sh`, MariaDB at `172.17.0.1:3306` (earlier tests used MariaDB 11.8.6 from the Ubuntu archive as a stand-in) |
| Kernel features missing | 802.1Q VLAN interfaces, Open vSwitch kernel module, dummy interfaces, IPv6 |

## What passed

| Area | What was exercised | Result |
|------|--------------------|--------|
| Static checks | `shellcheck -x` on all shell scripts (`-s sh` for the POSIX ones); `docker compose config` on the compose file | clean / valid |
| Secrets | `scripts/init-secrets.sh`: all secrets, lab CA, `radius` and `webserver` certificates, SAN and key usage; second run keeps files; git ignores them | OK |
| SQL | schema and `seed-users.sh`: tables created, `radius` account is `SELECT`-only (an `INSERT` fails with error 1142), `radadmin` has all privileges on `radius`, test user seeded, running `scripts/db-up.sh` again is idempotent | OK on the official `mariadb:11.4` image |
| Fresh clone of the published repository | `check-prereqs.sh`, `init-secrets.sh`, `build-images.sh` (node on the Ubuntu base), `db-up.sh`, `kathara lstart --noterminals`, `verify-lab.sh` with the stand-in router | 34 passed; the 2 failures are the stand-in router (no zone policy, no published port 8080) |
| Suricata 7 | `suricata -T` with the lab config and rules on Suricata 7.0.17 (the series Debian 13 ships; the lab was developed on 8.0): 5 rules loaded, 0 failed | OK |
| RADIUS and 802.1X | EAP-MD5 accepted; EAP-TTLS/PAP accepted (certificate checked against the lab CA); wrong password rejected and the port stays closed; supplicant/server method mismatch rejected; RADIUS started 25 s after the client still ends authorized | OK |
| Switch gating | per-MAC OpenFlow permit appears on authorization and disappears on logoff; the closed port receives no broadcasts, the open one does; logoff/logon cycle repeated | OK |
| DHCP | the real OpenWrt dnsmasq leased `10.34.40.x` with gateway `10.34.40.1`, DNS `10.34.10.53`, domain `kathara.lab`, 3600 s | OK |
| Firewall policy | on the real OpenWrt node, 22 checks (below); the log is free of crash loops after the image fix | 22 / 22 |
| NAT and port forward | the "internet" server saw the firewall's WAN address as source for usr and nac traffic; a request to the published port reached the web server | OK |
| IPS | normal request 200; sqlmap user agent dropped (`curl` prints `000`) and logged as `blocked` in `eve.json`; `../` in a URI dropped after a live rule reload; SYN burst alert; ICMP alerts; traffic from VLAN 20 to VLAN 10 crosses Suricata | OK |
| DNS | A, PTR, CNAME and NXDOMAIN answers, from `usermachine` across VLANs | OK |
| Web and TLS | HTTP and HTTPS 200 from other VLANs; `pq`: TLS 1.3, X25519MLKEM768, `TLS_AES_256_GCM_SHA384`, a classical-only client is refused (handshake failure); `cnsa2`: ML-KEM-1024 and an ML-DSA-87 certificate verified against the PQ lab CA, classical-only refused; back to `standard` | OK |
| EveBox | API answers 401 without login; login with the generated password 200, wrong password 401 | OK |
| `verify-lab.sh` | cold start of the full ten-node lab from this tree (OpenWrt replaced by a stand-in, see below), then the check with a 150 s settle window: 34 passed, 2 failed, firewall node skipped. The two failures are what the stand-in router cannot provide (no zone policy: VLAN 20 can reach VLAN 30; no published port 8080); both behaviours passed on the real OpenWrt node | as expected |
| `check-prereqs.sh` | runs, and correctly reports the missing 802.1Q and Open vSwitch kernel support of the sandbox | OK |

The 22 firewall checks: usr to the web server on 80 and 443 and by ping; nac to the web server on 80; sec to the web server on port 8080,
to usr and to nac; usr to its own gateway; usr and nac to a web server on the Docker host standing in for the internet. Denied (rejected immediately):
usr and nac to the web server on port 8080; web server to usr and to sec; usr to sec and to nac; nac to sec and to usr; sec to the
internet; web server to the internet (only the DNS server may leave); usr and nac to closed ports on the firewall itself.

## Differences between the test and a real deployment

1. **Debian 13 was not tested.** The node image defaults to `debian:trixie` as in `AGENTS.md`, but every test ran on Ubuntu 26.04, whose packages
   are probably newer than Debian 13's (the test image had Suricata 8.0 and Open vSwitch 3.7). Package names and options were
   chosen to be common to both. Expect to fix small things on the first build; `suricata -T` and `freeradius -C` run at startup and say what is wrong.
2. **The 802.1Q-tagged trunk was not tested on the real OpenWrt node.** The sandbox kernel cannot create VLAN interfaces, so the full
   ten-node run used a stand-in router (an Ubuntu node with Open vSwitch router-on-a-stick) instead of OpenWrt. The real OpenWrt
   node, its DHCP and its policy were tested separately in a smaller lab in which each VLAN had its own NIC (the `FW_DEV_*` overrides).
   The `eth0.10`-`eth0.40` sub-interfaces that `configure.sh` creates in the real topology are therefore untested here.
3. **Open vSwitch ran in the userspace datapath** (`netdev`). The kernel datapath is untested.
4. **daloRADIUS was never run.** `lirantal/daloradius` is not available on Docker Hub (pulling it is denied), so the optional `--daloradius` profile builds the
   image from the official repository, pinned to a commit. That build is Debian-based and was not possible in the sandbox, and the database settings
   passed to it follow the upstream `init.sh` but were not exercised. MariaDB 11.4 and phpMyAdmin 5.2 from `compose/` were started and checked
   (see above). **A bug found by that run and fixed:** the official image runs `docker-entrypoint-initdb.d` hooks as the unprivileged `mysql` user, which cannot read
   the mode-600 secret files, so the accounts and the test user were silently not created. They are now created by `compose/seed-users.sh`, which
   `scripts/db-up.sh` runs through `docker exec` as root.
5. **The Kali image was not built** (`http.kali.org` was not reachable). In the sandbox the Kali node ran the node image, so the Kali tools were not exercised.
6. **WSL2 and Windows 11 were not tested.** In particular the 802.1Q and Open vSwitch kernel support of the WSL2 kernel is unknown;
   `scripts/check-prereqs.sh` reports it.
7. **The AI assistant** (`ai-agent/`) was tested at the script and API level (Open Terminal setup, key permissions, authentication, `pwd`,
   `whoami`, `os-release` through the API), and `ai-agent/scripts/demo-lab.sh` ran seven read-only commands through the API against the running lab.
   No language model was connected, so how well a particular Ollama model follows the instructions is untested. The Open WebUI image could not be
   pulled in the sandbox (its registry's blob host was not reachable), so `start-open-webui.sh` and the Open WebUI side of the Open Terminal connection were not run.
8. The lab was not tested with more than one client per VLAN, with IPv6, or under load.

## Known limitations

- A client that starts before the firewall has finished booting retries (`nac-auth.sh start` waits and retries up to three times). If
  it still has no address after a minute, run `nac-auth.sh logon` on `nacclient`.
- Every container sees the whole lab directory, including `shared/secrets`, at `/hostlab`.
- EAP-MD5 requires the user's clear-text password in SQL.
- Kathara's `exec` prints a harmless decoding error when a command emits non-UTF-8 bytes.
- `kathara lstart` publishes ports on all host interfaces (see the README's security notes).

## Reproducing

```bash
scripts/check-prereqs.sh                 # host
scripts/init-secrets.sh && scripts/build-images.sh && scripts/db-up.sh
kathara lstart --noterminals
VERIFY_WAIT=120 scripts/verify-lab.sh    # every node, read-only
scripts/pq-demo.sh pq && scripts/pq-demo.sh standard
```

If your Docker host cannot do 802.1Q, `scripts/verify-lab.sh` fails on the firewall's VLAN gateways: that is the check doing its job.
Everything else in `verify-lab.sh` is expected to pass on a healthy lab.
