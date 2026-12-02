#!/usr/bin/env python3
"""Discord voice server stand-in for the suite: answers an IP Discovery request (type 1, length 70, SSRC, 64
bytes address, port) with the reply of a voice server (type 2, length 70, the same SSRC, the address and port it saw).

  127.0.0.40:50001  answers every request (a voice server that is open without bypass)
  127.0.0.41:50001  a DPI that judges the FIRST datagram of a flow: a request that comes first from its source is
                    "blocked" (never answered, nor is anything later from that source); a source that sent anything
                    else first (the fakes of a strategy) gets its request answered
  127.0.0.42        nothing listens: a server that never answers

Usage: voice_stub.py   (runs until killed; one line per answered request on stdout)
"""
import select, socket, struct, sys, time

def disc(d):
    return len(d) == 74 and struct.unpack('>HH', d[:4]) == (1, 70)

socks = {}
for ip in ('127.0.0.40', '127.0.0.41'):
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    s.bind((ip, 50001))
    socks[s] = ip
first = {}  # (ip, src) -> (ok, time) for the DPI one
while True:
    r, _, _ = select.select(list(socks), [], [], 5)
    now = time.time()
    for k in [k for k, v in first.items() if now - v[1] > 30]:
        del first[k]
    for s in r:
        d, a = s.recvfrom(2048)
        ip = socks[s]
        if ip == '127.0.0.41':
            key = (ip, a)
            if key not in first:
                first[key] = (not disc(d), now)
            if not first[key][0]:
                continue
        if not disc(d):
            continue
        ssrc = struct.unpack('>I', d[4:8])[0]
        addr = a[0].encode().ljust(64, b'\0')
        s.sendto(struct.pack('>HHI', 2, 70, ssrc) + addr + struct.pack('>H', a[1]), a)
        print('answered', ip, a, flush=True)
