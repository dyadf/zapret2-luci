import hashlib, hmac, os, select, socket, struct, threading

USER, PASS, REALM, NONCE = "suiteuser", "suitepass", "suite", "n0nce"
KEY = hashlib.md5(("%s:%s:%s" % (USER, REALM, PASS)).encode()).digest()
COOKIE = b"\x21\x12\xa4\x42"
ALIAS = {"127.0.0.60": "127.0.0.62", "127.0.0.61": "127.0.0.63"}
BACK = {v: k for k, v in ALIAS.items()}
COUNT = {"alloc": 0, "perm": 0, "send": 0, "data": 0, "badauth": 0}


def attr(t, v):
    return struct.pack(">HH", t, len(v)) + v + b"\0" * ((4 - len(v) % 4) % 4)


def attrs(m):
    r, o, n = {}, 20, 20 + struct.unpack(">H", m[2:4])[0]
    while o + 4 <= n:
        t, l = struct.unpack(">HH", m[o:o + 4])
        r.setdefault(t, (m[o + 4:o + 4 + l], o))
        o += 4 + ((l + 3) & ~3)
    return r


def xaddr(ip, port):
    a = socket.inet_aton(ip)
    return b"\0\x01" + struct.pack(">H", port ^ 0x2112) + bytes(x ^ y for x, y in zip(a, COOKIE))


def rxaddr(v):
    return socket.inet_ntoa(bytes(x ^ y for x, y in zip(v[4:8], COOKIE))), struct.unpack(">H", v[2:4])[0] ^ 0x2112


def reply(t, tid, body):
    return struct.pack(">HH", t, len(body)) + COOKIE + tid + body


def authed(m, a):
    if 0x0008 not in a or a.get(0x0006, (b"",))[0] != USER.encode() or a.get(0x0015, (b"",))[0] != NONCE.encode():
        return False
    v, o = a[0x0008]
    pre = m[:2] + struct.pack(">H", o - 20 + 24) + m[4:o]
    return hmac.compare_digest(hmac.new(KEY, pre, "sha1").digest(), v)


def err(t, tid, code, nonce=True):
    body = attr(0x0009, b"\0\0" + bytes([code // 100, code % 100]) + b"auth")
    if nonce:
        body += attr(0x0014, REALM.encode()) + attr(0x0015, NONCE.encode())
    return reply(t | 0x0110, tid, body)


def peer_echo(ip, port):
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.bind((ip, port))
    while True:
        d, a = s.recvfrom(4096)
        if len(d) >= 20 and d[4:8] == COOKIE and d[:2] == b"\0\x01":
            s.sendto(reply(0x0101, d[8:20], attr(0x0020, xaddr(a[0], a[1]))), a)
        else:
            s.sendto(d, a)


def server(port):
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.bind(("127.0.0.1", port))
    allocs = {}
    while True:
        socks = [s] + [x["relay"] for x in allocs.values()]
        r, _, _ = select.select(socks, [], [], 1)
        for so in r:
            if so is s:
                m, cl = s.recvfrom(4096)
                if len(m) < 20 or m[4:8] != COOKIE:
                    continue
                t, tid, a = struct.unpack(">H", m[:2])[0], m[8:20], attrs(m)
                if t == 0x0016:
                    x = allocs.get(cl)
                    if x and 0x0012 in a and 0x0013 in a:
                        ip, p = rxaddr(a[0x0012][0])
                        if ip in x["perms"]:
                            COUNT["send"] += 1
                            x["relay"].sendto(a[0x0013][0], (ALIAS.get(ip, ip), p))
                    continue
                if t in (0x0003, 0x0008, 0x0004) and not authed(m, a):
                    if 0x0008 in a:
                        COUNT["badauth"] += 1
                    s.sendto(err(t, tid, 401), cl)
                    continue
                if t == 0x0003:
                    if cl not in allocs:
                        rs = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
                        rs.bind(("127.0.0.1", 0))
                        allocs[cl] = {"relay": rs, "perms": set(), "client": cl}
                        COUNT["alloc"] += 1
                    ra = allocs[cl]["relay"].getsockname()
                    s.sendto(reply(0x0103, tid, attr(0x0016, xaddr(ra[0], ra[1])) + attr(0x0020, xaddr(cl[0], cl[1])) + attr(0x000d, struct.pack(">I", 600))), cl)
                elif t == 0x0008:
                    x = allocs.get(cl)
                    ip, _ = rxaddr(a[0x0012][0])
                    if ip.startswith("127.0.0.9"):
                        s.sendto(err(t, tid, 403, False), cl)
                        continue
                    x["perms"].add(ip)
                    COUNT["perm"] += 1
                    s.sendto(reply(0x0108, tid, b""), cl)
                elif t == 0x0004:
                    s.sendto(reply(0x0104, tid, attr(0x000d, struct.pack(">I", 600))), cl)
            else:
                x = next(v for v in allocs.values() if v["relay"] is so)
                d, pa = so.recvfrom(4096)
                pa = (BACK.get(pa[0], pa[0]), pa[1])
                if pa[0] in x["perms"]:
                    COUNT["data"] += 1
                    s.sendto(reply(0x0017, os.urandom(12), attr(0x0012, xaddr(pa[0], pa[1])) + attr(0x0013, d)), x["client"])


def start():
    for ip, port in (("127.0.0.62", 1400), ("127.0.0.63", 598), ("127.0.0.9", 1400)):
        threading.Thread(target=peer_echo, args=(ip, port), daemon=True).start()
    threading.Thread(target=server, args=(3479,), daemon=True).start()
