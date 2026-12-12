#!/usr/bin/env python3
"""Разбор TLS 1.3 рукопожатия внутри EAP-TTLS из pcap.

Понимает два вида захвата:
  * EAPOL (ethertype 0x888e)  - nacclient <-> коммутатор (hostapd)
  * RADIUS (UDP 1812)         - коммутатор <-> radius, EAP-Message (attr 79)

Только стандартная библиотека. Запуск:  python3 analyze-pcap.py file.pcap
"""
import struct
import sys

GROUPS = {
    0x0017: "secp256r1", 0x0018: "secp384r1", 0x0019: "secp521r1",
    0x001D: "x25519", 0x001E: "x448",
    0x0200: "MLKEM512", 0x0201: "MLKEM768", 0x0202: "MLKEM1024",
    0x11EB: "SecP256r1MLKEM768", 0x11EC: "X25519MLKEM768",
    0x11ED: "SecP384r1MLKEM1024", 0x6399: "X25519Kyber768Draft00",
}
SUITES = {0x1301: "TLS_AES_128_GCM_SHA256", 0x1302: "TLS_AES_256_GCM_SHA384",
          0x1303: "TLS_CHACHA20_POLY1305_SHA256"}
SIGALGS = {0x0904: "mldsa44", 0x0905: "mldsa65", 0x0906: "mldsa87",
           0x0403: "ecdsa_secp256r1_sha256", 0x0503: "ecdsa_secp384r1_sha384",
           0x0804: "rsa_pss_rsae_sha256", 0x0805: "rsa_pss_rsae_sha384",
           0x0806: "rsa_pss_rsae_sha512"}
REC = {20: "ChangeCipherSpec", 21: "Alert", 22: "Handshake", 23: "ApplicationData(encrypted)"}


def g(v):
    return "%s(0x%04x)" % (GROUPS.get(v, "?"), v)


def read_pcap(path):
    d = open(path, "rb").read()
    magic = d[:4]
    if magic in (b"\xd4\xc3\xb2\xa1", b"\x4d\x3c\xb2\xa1"):
        e = "<"
    elif magic in (b"\xa1\xb2\xc3\xd4", b"\xa1\xb2\x3c\x4d"):
        e = ">"
    else:
        raise SystemExit("не классический pcap: %r" % magic)
    linktype = struct.unpack(e + "I", d[20:24])[0]
    pos, n = 24, 0
    while pos + 16 <= len(d):
        _, _, incl, _ = struct.unpack(e + "IIII", d[pos:pos + 16])
        pos += 16
        yield n, linktype, d[pos:pos + incl]
        pos += incl
        n += 1


def eap_from_frame(linktype, fr):
    """-> (kind, EAP packet bytes) or None"""
    if linktype == 1:      # Ethernet
        off, et = 12, struct.unpack(">H", fr[12:14])[0]
        off = 14
        while et in (0x8100, 0x88A8):
            et = struct.unpack(">H", fr[off + 2:off + 4])[0]
            off += 4
    elif linktype == 113:  # Linux cooked
        et, off = struct.unpack(">H", fr[14:16])[0], 16
    else:
        return None
    if et == 0x888E and len(fr) >= off + 4:   # EAPOL
        typ, ln = fr[off + 1], struct.unpack(">H", fr[off + 2:off + 4])[0]
        if typ == 0 and ln:
            return "EAPOL", fr[off + 4:off + 4 + ln]
    elif et == 0x0800:                          # IPv4 / UDP / RADIUS
        ihl = (fr[off] & 0x0F) * 4
        if fr[off + 9] != 17:
            return None
        sp, dp = struct.unpack(">HH", fr[off + ihl:off + ihl + 4])
        if 1812 not in (sp, dp):
            return None
        r = fr[off + ihl + 8:]
        if len(r) < 20:
            return None
        code, _, ln = struct.unpack(">BBH", r[:4])
        ln = min(ln, len(r))
        eap, p = b"", 20
        while p + 2 <= ln:
            t, l = r[p], r[p + 1]
            if l < 2:
                break
            if t == 79:
                eap += r[p + 2:p + l]
            p += l
        if eap:
            return "RADIUS", eap
    return None


def tls_records(buf):
    out, p = [], 0
    while p + 5 <= len(buf):
        ct, ver, ln = struct.unpack(">BHH", buf[p:p + 5])
        out.append((ct, ver, buf[p + 5:p + 5 + ln], ln))
        p += 5 + ln
    return out


def exts(b):
    res, p = {}, 0
    while p + 4 <= len(b):
        t, l = struct.unpack(">HH", b[p:p + 4])
        res[t] = b[p + 4:p + 4 + l]
        p += 4 + l
    return res


def parse_hello(hs, is_client):
    typ = hs[0]
    body = hs[4:]
    p = 2 + 32
    sl = body[p]; p += 1 + sl
    info = {}
    if is_client:
        cl = struct.unpack(">H", body[p:p + 2])[0]; p += 2
        info["suites"] = [struct.unpack(">H", body[p + i:p + i + 2])[0] for i in range(0, cl, 2)]
        p += cl
        p += 1 + body[p]
    else:
        info["suite"] = struct.unpack(">H", body[p:p + 2])[0]; p += 3
    el = struct.unpack(">H", body[p:p + 2])[0]
    e = exts(body[p + 2:p + 2 + el])
    if is_client:
        if 0x000A in e:
            n = struct.unpack(">H", e[0x000A][:2])[0]
            info["groups"] = [struct.unpack(">H", e[0x000A][2 + i:4 + i])[0] for i in range(0, n, 2)]
        if 0x0033 in e:
            ks, q, ent = e[0x0033], 2, []
            while q + 4 <= len(ks):
                gid, kl = struct.unpack(">HH", ks[q:q + 4]); ent.append((gid, kl)); q += 4 + kl
            info["key_share"] = ent
        if 0x002B in e:
            n = e[0x002B][0]
            info["versions"] = [struct.unpack(">H", e[0x002B][1 + i:3 + i])[0] for i in range(0, n, 2)]
        if 0x000D in e:
            n = struct.unpack(">H", e[0x000D][:2])[0]
            info["sigalgs"] = [struct.unpack(">H", e[0x000D][2 + i:4 + i])[0] for i in range(0, n, 2)]
    else:
        if 0x0033 in e:
            gid, kl = struct.unpack(">HH", e[0x0033][:4]); info["key_share"] = (gid, kl)
        if 0x002B in e:
            info["version"] = struct.unpack(">H", e[0x002B][:2])[0]
    return info


def main(path):
    msgs = []                      # reassembled EAP-TTLS messages: (frame_no, dir, kind, bytes)
    bufs = {"c2s": b"", "s2c": b""}
    kinds = set()
    eap_seen = 0
    for n, lt, fr in read_pcap(path):
        r = eap_from_frame(lt, fr)
        if not r:
            continue
        kind, eap = r
        kinds.add(kind)
        code, _, ln = struct.unpack(">BBH", eap[:4])
        if code not in (1, 2) or len(eap) < 6 or eap[4] != 21:   # EAP-TTLS only
            continue
        eap_seen += 1
        d = "s2c" if code == 1 else "c2s"
        fl, data = eap[5], eap[6:ln]
        if fl & 0x80:
            data = data[4:]
        bufs[d] += data
        if not (fl & 0x40):        # last fragment
            if bufs[d]:
                msgs.append((n, d, kind, bufs[d]))
            bufs[d] = b""
    print("Файл: %s   (слой: %s, EAP-TTLS пакетов: %d)" % (path, "/".join(sorted(kinds)) or "-", eap_seen))
    tot = {"c2s": 0, "s2c": 0}
    hello = 0
    for n, d, kind, buf in msgs:
        tot[d] += len(buf)
        arrow = "nacclient -> radius" if d == "c2s" else "radius -> nacclient"
        recs = tls_records(buf)
        desc = []
        for ct, ver, body, ln in recs:
            desc.append("%s %dB" % (REC.get(ct, ct), ln))
            if ct == 22 and body and body[0] in (1, 2):
                hello += 1
                info = parse_hello(body, body[0] == 1)
                print("\n=== %s (кадр #%d) ===" % ("ClientHello" if body[0] == 1 else "ServerHello", n))
                if body[0] == 1:
                    print("  supported_versions : %s" % ", ".join("TLS1.3" if v == 0x0304 else "0x%04x" % v for v in info.get("versions", [])))
                    print("  cipher suites      : %s" % ", ".join(SUITES.get(s, "0x%04x" % s) for s in info["suites"]))
                    print("  supported_groups   : %s" % ", ".join(g(x) for x in info.get("groups", [])))
                    print("  key_share (клиент) : %s" % ", ".join("%s, ключ %d байт" % (g(a), b) for a, b in info.get("key_share", [])))
                    print("  signature_algorithms: %s" % ", ".join("%s(0x%04x)" % (SIGALGS.get(s, "?"), s) for s in info.get("sigalgs", [])))
                else:
                    gid, kl = info["key_share"]
                    print("  версия TLS         : %s" % ("TLS1.3" if info.get("version") == 0x0304 else info.get("version")))
                    print("  выбранный шифр     : %s" % SUITES.get(info["suite"], hex(info["suite"])))
                    print("  key_share (сервер) : %s, шифртекст KEM %d байт" % (g(gid), kl))
        print("  [%s, %s] TLS-записи: %s" % (kind, arrow, "; ".join(desc)))
    print("\nИтого передано TLS-данных: nacclient->radius %d байт, radius->nacclient %d байт" % (tot["c2s"], tot["s2c"]))
    if not hello:
        print("ClientHello/ServerHello в захвате не найдены (захват начат после рукопожатия?)")


if __name__ == "__main__":
    main(sys.argv[1])
