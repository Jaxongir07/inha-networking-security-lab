# Knowledge Base — Open vSwitch in the Kathara NAC lab

Purpose: reference for the Kathara AI Assistant when it inspects or troubleshoots the `switch` node.

Source and trust level:

- Lab facts in section 1 come from `shared/switch/init.sh` and `shared/switch/nac-event.sh` in this repository.
  They describe what the scripts *configure*. Always confirm against the running switch.
- Every read-only command in sections 3 and 5 was run against a live switch of this lab (Open vSwitch 3.7.1,
  userspace datapath) and returned exit status 0. Option names were checked against the Open vSwitch manual pages
  (`ovs-vsctl(8)`, `ovs-ofctl(8)`, `ovs-appctl(8)`, `ovs-vswitchd.conf.db(5)`). The lab image installs the
  distribution package, so the version may differ (`ovs-vsctl --version`). If behaviour differs from this
  document, report the discrepancy.
- Nothing here is an instruction to change the lab. Changes follow the approval workflow in
  `ai-agent/instructions/kathara-ai-assistant.md`.

---

## 1. How the lab uses OVS

Bridge: `br0` (created by `shared/switch/init.sh`, started from `switch.startup`). Node name in Kathara: `switch`.
Find the real container name with `kathara linfo` / `docker ps` before using `docker exec` or `kathara connect switch`.

The bridge runs with `fail_mode=secure`: without OpenFlow rules nothing is forwarded. The rules are installed by
`init.sh` (base rules) and by `nac-event.sh` (one rule per authorized client). Every flow of the NAC logic carries the
cookie prefix `0x4e41` ("NA"), so they can be listed or removed by cookie without touching anything else.

| Interface | `lab.conf` collision domain | OVS role | Connected device |
|-----------|-----------------------------|----------|------------------|
| eth0 | `trunksw` | trunk, `trunks=10,20,30,40` | suricata (inline IPS) -> firewall |
| eth1 | `linkweb` | access, `tag=10` | webserver (VLAN 10) |
| eth2 | `linkdns` | access, `tag=10` | dns (VLAN 10) |
| eth3 | `linkuser` | access, `tag=20` | usermachine (VLAN 20) |
| eth4 | `linkkali` | access, `tag=30` | kali (VLAN 30) |
| eth5 | `linknac` | **not** an OVS port; member of the Linux bridge `br-nac` | nacclient (802.1X) |
| eth6 | `linkradius` | **not** an OVS port; address `10.34.50.1/24` | radius (`10.34.50.2`) |
| nac-ovs | (virtual) | access, `tag=40`; veth peer of `nac-br` in `br-nac` | the NAC client, once authorized |

Interface numbers follow the `switch[N]=` lines in `lab.conf`. The OpenFlow port numbers are different (`ofport`):
check them with `ovs-vsctl get Interface <name> ofport`; do not assume them.

802.1X path (wired NAC, VLAN 40):

```
nacclient eth0 -- eth5 [br-nac] -- veth nac-br <-> nac-ovs -- br0 (access VLAN 40) -- eth0 trunk -- suricata -- firewall
                    |
               hostapd (interface=eth5, driver=wired) --RADIUS--> eth6 10.34.50.1 -> radius 10.34.50.2:1812
```

- The Linux bridge `br-nac` exists because a port owned by Open vSwitch does not deliver the link-local EAPOL frames
  to `hostapd`; a Linux bridge passes them up, so `hostapd` can listen on `eth5`.
- `hostapd` relays EAP to FreeRADIUS and tracks the station state. `hostapd_cli -i eth5 -a /shared/switch/nac-event.sh`
  runs the event script for every `AP-STA-CONNECTED` / `AP-STA-DISCONNECTED` event.
- The event script opens and closes the port in Open vSwitch:

| Cookie | Priority | Match | Action | Meaning |
|--------|----------|-------|--------|---------|
| `0x4e410001` | 300 | `in_port=<nac-ovs>,dl_src=<client MAC>` | NORMAL | this client is authorized (added on connect, deleted on disconnect) |
| `0x4e410000` | 200 | `in_port=<nac-ovs>` | drop | everything else from the NAC port is blocked |
| `0x4e410000` | 100 | any | NORMAL | ordinary L2 switching (VLAN rules of the ports apply) |
| `0x4e410000` | 0 | any | drop | explicit default |

- Higher priority wins. A MAC that has not authenticated is caught by the priority-200 drop; after authorization the
  priority-300 rule for that MAC overrides it.
- While no client is authorized, the OpenFlow port `nac-ovs` is set to `no-flood`, so VLAN 40 broadcasts are not sent
  into the closed port; the event script switches it back to `flood` when a client is authorized
  (`ovs-ofctl show br0` prints `config: NO_FLOOD` for `nac-ovs` while it is closed and `config: 0` while a client is authorized).
- The event script writes `/shared/logs/switch/nac.log` (the host sees it as `shared/logs/switch/nac.log`).
  `hostapd` logs to `/var/log/hostapd.log` inside the switch container.
- `hostapd`'s configuration file `/etc/hostapd/lab-wired.conf` contains the RADIUS shared secret. **Never print it.**

Persistence:

- OVS **configuration** (`ovs-vsctl` changes) lives in the OVSDB inside the container. It is lost when the lab is recreated.
- OpenFlow **flows** live only in the running `ovs-vswitchd`. They are not stored in OVSDB.
- The persistent definition of this switch is `switch.startup` plus `shared/switch/*`. Editing those files is a persistent change and needs approval.
- The Open vSwitch datapath is chosen by `OVS_DATAPATH` in `shared/lab.env` (`auto`: kernel module if the Docker host has one,
  otherwise the userspace datapath `netdev`, which needs `/dev/net/tun` inside the container).

---

## 2. Which tool answers which question

| Tool | Talks to | Use it for |
|------|----------|------------|
| `ovs-vsctl` | OVSDB (`ovsdb-server`) | bridges, ports, interfaces, VLAN tags and trunks, fail mode |
| `ovs-ofctl` | OpenFlow on the bridge | flow table, port statistics, adding/removing flows, port flood config |
| `ovs-appctl` | running daemon | MAC learning table (fdb), packet trace, datapath type, logging |
| `hostapd_cli` | hostapd control socket | 802.1X authenticator state and stations |

The lab scripts call `ovs-ofctl` without `-O` (its default OpenFlow version). Do the same for anything that changes state;
`-O OpenFlow13` also works for the read-only `show` and `dump-flows` commands. Add `--timeout=15` to `ovs-vsctl` so a
stuck database does not hang the shell.

---

## 3. Read-only inspection (no approval needed)

Run these inside the `switch` container (`kathara connect switch`, or `docker exec <container> ...` after discovering the name).

```bash
ovs-vsctl --version
ovs-vsctl --timeout=15 show                      # bridges, ports, VLAN tag/trunks, fail_mode, datapath_type
ovs-vsctl --timeout=15 list-br
ovs-vsctl --timeout=15 list-ports br0
ovs-vsctl --timeout=15 get-fail-mode br0         # expected: secure
ovs-vsctl --timeout=15 get Bridge br0 datapath_type    # "netdev" = userspace; empty = kernel datapath
ovs-vsctl --timeout=15 get Port eth1 tag         # access VLAN of a port (empty = not an access port)
ovs-vsctl --timeout=15 get Port eth0 trunks      # expected [10, 20, 30, 40]
ovs-vsctl --timeout=15 get Port eth0 vlan_mode
ovs-vsctl --timeout=15 get Interface nac-ovs ofport    # OpenFlow port number used in flows
ovs-vsctl --timeout=15 -f table --columns=name,tag,trunks,vlan_mode list Port   # compact VLAN table

ovs-ofctl show br0                               # OpenFlow port numbers, names, link state, NO_FLOOD
ovs-ofctl dump-ports-desc br0
ovs-ofctl dump-flows br0                         # flows with n_packets / n_bytes counters
ovs-ofctl --no-stats dump-flows br0              # clean copy without counters (for backups)
ovs-ofctl dump-flows br0 cookie=0x4e410001/-1    # only the per-client "authorized" flows
ovs-ofctl dump-ports br0                         # per-port rx/tx/drop counters
ovs-ofctl dump-tables br0

ovs-appctl fdb/show br0                          # learned MAC / VLAN / port / age
ovs-appctl ofproto/list
ovs-appctl dpif/show                             # which datapath is in use and its ports
ovs-appctl bridge/dump-flows br0                 # flows as seen by the bridge
```

Also useful (other tools on the same node):

```bash
ip -br link ; ip -br addr
pgrep -a ovs-vswitchd ; pgrep -a hostapd
hostapd_cli -i eth5 status                       # 802.1X authenticator state
hostapd_cli -i eth5 all_sta                      # stations and [AUTHORIZED] flags
tail -n 50 /shared/logs/switch/nac.log
tail -n 50 /var/log/hostapd.log
tail -n 50 /var/log/openvswitch/ovs-vswitchd.log
```

(`hostapd_cli all_sta` prints station details; read the MAC and `flags=` lines only.)

### Reading `dump-flows`

Example from a running lab with one authorized client:

```
cookie=0x4e410001, ... priority=300,in_port=6,dl_src=ea:12:62:8a:9c:18 actions=NORMAL
cookie=0x4e410000, ... priority=200,in_port=6 actions=drop
cookie=0x4e410000, ... priority=100 actions=NORMAL
cookie=0x4e410000, ... priority=0 actions=drop
```

- `priority=N,<match> actions=<action>` - one rule. The highest priority that matches is applied.
- `n_packets` / `n_bytes` - hit counters. A rule with `n_packets=0` has never matched.
- `actions=NORMAL` - ordinary L2 switching using MAC learning and the VLAN rules of the ports (`fdb/show` shows the result).
- `actions=drop` - packet discarded.
- `dump-flows` does not sort for you; compare priorities manually.

### Tracing a packet (read-only)

`ofproto/trace` simulates a packet through the flow table without sending anything.

```bash
ovs-appctl ofproto/trace br0 "in_port=nac-ovs,dl_src=<client-mac>,dl_dst=ff:ff:ff:ff:ff:ff"
```

Observed results in this lab (the interesting lines of the output):

```
authorized MAC:  0. in_port=6,dl_src=ea:12:..., priority 300, cookie 0x4e410001     Datapath actions: push_vlan(vid=40,pcp=0),1,2
unknown MAC:     0. in_port=6, priority 200, cookie 0x4e410000                      Datapath actions: drop
```

The line starting with `0.` names the rule that decides; `Datapath actions` is the final outcome.

---

## 4. VLAN model (from `ovs-vswitchd.conf.db(5)`)

| `vlan_mode` | Meaning |
|-------------|---------|
| `access` | untagged frames in/out, implicitly in VLAN `tag`; `trunks` must be empty |
| `trunk` | tagged frames for the VLANs in `trunks` (empty = all VLANs); `tag` must be empty |
| `native-untagged` | trunk plus one untagged native VLAN (`tag`) |
| `native-tagged` | trunk plus a tagged native VLAN (`tag`) |
| `dot1q-tunnel` | Q-in-Q; not used in this lab |

- If `vlan_mode` is empty and `tag` is set, the port is an access port. If both are empty, it is a trunk.
  (`ovs-vsctl get Port eth1 vlan_mode` prints `[]` for the lab's access ports: the column is empty and the mode is derived from `tag`.)
- In this lab `eth0` is the trunk with `trunks=10,20,30,40`. Frames for VLANs not listed in `trunks` are not forwarded on that port.
- `nac-ovs` is access VLAN 40, so only authorized NAC traffic reaches VLAN 40 on the trunk.
- A VLAN with no matching access/trunk membership on a port is simply not forwarded there. Check `tag`/`trunks` before suspecting flows.

---

## 5. Troubleshooting recipes

Always inspect first, then change only after approval.

**A host in VLAN 10/20/30 cannot reach its gateway**

1. `ovs-vsctl show` - is the host-facing port present with the expected `tag` (eth1/eth2 = 10, eth3 = 20, eth4 = 30)?
2. `ovs-ofctl show br0` - is the port link state up (no `LINK_DOWN`)?
3. `ovs-appctl fdb/show br0` - is the host MAC learned on the expected port and VLAN? Is the gateway MAC learned on port 1 (`eth0`)?
4. `ovs-ofctl dump-flows br0` - the base flows must be present (cookie `0x4e410000`, priority 100 NORMAL). With `fail_mode=secure`, an empty flow table means nothing is forwarded.
5. Check the upstream path: suricata `eth0`/`eth1` (inline IPS drops show in `shared/logs/suricata/eve.json`), then the firewall's VLAN interface for that VLAN.

**NAC client gets no DHCP address after successful authentication**

1. On the client: `wpa_cli -p /var/run/wpa_supplicant -i eth0 status` - expect `suppPortStatus=Authorized`.
2. On the switch: `hostapd_cli -i eth5 all_sta` - expect `flags=[AUTHORIZED]` for the client MAC.
3. On the switch: `tail /shared/logs/switch/nac.log` - expect `AUTHORIZED <MAC> -> VLAN40 via nac-ovs`.
4. `ovs-ofctl dump-flows br0 cookie=0x4e410001/-1` - one priority-300 rule for the client MAC must exist while authorized.
5. `ovs-ofctl show br0` - the `nac-ovs` port must show `config: 0`, not `config: NO_FLOOD`, while a client is authorized (DHCP discover is a broadcast).
6. `ovs-appctl fdb/show br0` - the client MAC should be learned on `nac-ovs` in VLAN 40.
7. Firewall node: confirm the `vlan40` interface and the DHCP server for VLAN 40 are up (`scripts/verify-lab.sh firewall`).

**NAC client stays unauthorized**

- Check `hostapd` is running and `radius` is reachable on the dedicated link (`ip -br addr show eth6` on the switch, then a ping to `10.34.50.2`).
- Both sides must use the same EAP method (`NAC_EAP` in `shared/lab.env`): a supplicant using EAP-MD5 against a server configured for EAP-TTLS/PAP is rejected.
- Authentication details belong to FreeRADIUS: `tail /var/log/freeradius/radius.log` on the `radius` node (one line per accept/reject, passwords are never logged).
  Do not print shared secrets or user passwords.

**Flows disappeared after a restart of ovs-vswitchd**

- Flows are not persisted. The base flows come from `shared/switch/init.sh`; the per-client flows come from `nac-event.sh`
  and are only re-created when `hostapd` reports the station again (the client re-authenticates). Report the discrepancy and propose
  re-running the approved startup logic or `nac-auth.sh logon` on the client; do not hand-craft flows without approval.

---

## 6. Changes: approval and rollback

The following are restricted operations in the assistant instructions and always need explicit administrator approval first:
modifying OpenFlow rules, restarting network services (including `ovs-vswitchd` and `hostapd`), changing persistent startup files, bypassing 802.1X.

Before an approved change, back up the current state inside the container (adjust the path to a location the administrator approves):

```bash
ovs-vsctl --timeout=15 show                                   > /tmp/ovs-show.before
ovs-vsctl --timeout=15 -f json list Port                      > /tmp/ovs-ports.before.json
ovs-ofctl --no-stats dump-flows br0                           > /tmp/ovs-flows.before
```

Typical approved operations (examples only):

```bash
# Change an access VLAN (persists only until the lab is recreated; update shared/switch/init.sh separately, with approval)
ovs-vsctl --timeout=15 set port eth1 tag=10

# Remove exactly one flow (--strict requires the same priority and match; the cookie narrows it further)
ovs-ofctl --strict del-flows br0 "cookie=0x4e410001/-1,priority=300,in_port=<ofport>,dl_src=<client-mac>"
```

Cautions:

- `ovs-ofctl replace-flows` makes the switch match the file exactly and **deletes every flow not in the file**.
  With a stale backup it would remove the live per-client flows. Do not use it here.
- `ovs-ofctl del-flows br0` without a match deletes **all** flows, including the base NORMAL rule. With `fail_mode=secure` that
  stops all forwarding. Never run it without a match and approval.
- Without `--strict`, `del-flows` matches by wildcard and may remove more than intended. Always include the cookie.
- Removing a client's priority-300 flow closes that client's port immediately; it is re-opened when `hostapd` next reports the station.
- After any change: re-run `ovs-vsctl show`, `dump-flows`, `fdb/show`, `scripts/verify-lab.sh switch nacclient`, and report the before/after difference.

---

## 7. Known documentation gaps to verify at run time

- Whether the running switch uses the OVS kernel datapath or the userspace datapath (`ovs-appctl dpif/show`, `ovs-vsctl get Bridge br0 datapath_type`).
- The actual OpenFlow port numbers (`ovs-vsctl get Interface <name> ofport`); never assume them.
- The actual Kathara container name for `switch`.
- The actual OVS version in the image (`ovs-vsctl --version`); this document was exercised on 3.7.1.
- The names of the host-side interfaces on a different `lab.conf` (`NAC_PORT_IFACE` in `shared/lab.env` defaults to `eth5`).
