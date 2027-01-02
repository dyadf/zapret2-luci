#!/bin/bash
# Exercise the generated cache rules on live connections. The two endpoints
# and the forwarding router each have a separate, disposable network namespace.
set -eu
cd "$(dirname "$0")/../.."
if [ "${1:-}" != --isolated ] || [ "$$" != 1 ]; then
    exec unshare -n -p -f --mount-proc --propagation private bash contrib/test/cache-stream.sh --isolated
fi
tmp=$(mktemp -d)
trap 'rm -f "$tmp"/{map,nets,built,keys,modes,ready,go,listen,rules,sc.rules,sc.built,sc.live}; rmdir "$tmp"' EXIT
for n in 1 2; do
    unshare -n sleep 60 &
    pid[$n]=$!
    ip link add r$n type veth peer name v$n
    ip addr add 192.0.$n.1/24 dev r$n
    ip link set r$n up
    ip link set v$n netns ${pid[$n]}
    nsenter -t ${pid[$n]} -n ip addr add 192.0.$n.2/24 dev v$n
    nsenter -t ${pid[$n]} -n ip link set v$n up
    nsenter -t ${pid[$n]} -n ip route add default via 192.0.$n.1
done
sysctl -qw net.ipv4.ip_forward=1
nft 'table inet track { chain forward { type filter hook forward priority -10; ct state established counter; }; }'
nsenter -t ${pid[2]} -n python3 - "$tmp" <<'PY' &
import socket, sys, pathlib, selectors
sel = selectors.DefaultSelector()
for kind in (socket.SOCK_STREAM, socket.SOCK_DGRAM):
    s = socket.socket(type=kind)
    s.bind(('192.0.2.2',443))
    if kind == socket.SOCK_STREAM:
        s.listen()
    sel.register(s, selectors.EVENT_READ)
pathlib.Path(sys.argv[1],'listen').touch()
while True:
    for key, _ in sel.select():
        s=key.fileobj
        if s.type == socket.SOCK_DGRAM:
            d,addr=s.recvfrom(1024)
            s.sendto(d,addr)
        elif s.getsockopt(socket.SOL_SOCKET,socket.SO_ACCEPTCONN):
            sel.register(s.accept()[0], selectors.EVENT_READ)
        else:
            d=s.recv(1024)
            if d: s.sendall(d)
            else: sel.unregister(s); s.close()
PY
wait_file() { for i in {1..100}; do [ ! -f "$tmp/$1" ] || return 0; sleep .05; done; return 1; }
wait_file listen
nsenter -t ${pid[1]} -n python3 - "$tmp" <<'PY' &
import pathlib,socket,sys,time
tmp=pathlib.Path(sys.argv[1])
def connect(kind):
    s=socket.socket(type=kind)
    s.settimeout(2)
    s.connect(('192.0.2.2',443))
    return s
def echo(s):
    s.sendall(b'segment')
    assert s.recv(16)==b'segment'
flows=[connect(k) for k in (socket.SOCK_STREAM,socket.SOCK_DGRAM)]
for s in flows: echo(s)
(tmp/'ready').touch()
for i in range(100):
    if (tmp/'go').exists(): break
    time.sleep(.05)
else: raise RuntimeError('router timeout')
for s in flows:
    echo(s)
    try: echo(connect(s.type))
    except ConnectionRefusedError: pass
    else: raise AssertionError('new connection was not refused')
print('PASS cache switch preserves existing TCP and UDP and refuses new attempts')
PY
client=$!
wait_file ready
WORK=$tmp
SC_NETS=$tmp/nets SC_GNETS=/dev/null SC_MODES=$tmp/modes SC_BUILT=$tmp/built SC_KEYS=$tmp/keys SC_T=zapret2_luci_skipcache
echo 192.0.2.0/24 > "$SC_NETS"
touch "$SC_MODES"
sc_migrate(){ :; }
sc_wanted(){ :; }
sc_nets_ensure(){ :; }
pd_devices(){ :; }
pd_match(){ :; }
pd_others(){ echo on; }
gvn_ready(){ return 1; }
c6_nets6(){ :; }
c6_active(){ return 1; }
sc_fold(){ :; }
sc_now(){ date +%s; }
c6_sig(){ echo off; }
sed -n '/^sc_live_sig()/,/^}/p; /^sc_apply()/,/^}/p' tools/root/usr/libexec/zapret2-luci/diag.sh | sed '/c6_sig >/d' > "$tmp/rules"
. "$tmp/rules"
set +eu
sc_apply || exit 1
[ -n "$(cut -d' ' -f4 "$SC_BUILT")" ] || exit 1
# A second apply must keep the original table and its rule handles.
before=$(nft -a list table inet "$SC_T" | head -n 1)
sc_apply || exit 1
case "$before" in *"handle "*) ;; *) exit 1 ;; esac
[ "$before" = "$(nft -a list table inet "$SC_T" | head -n 1)" ] || exit 1
echo 'PASS identical cache rules keep the live table'
touch "$tmp/go"
wait "$client" || exit 1

# No relay listener. Only a direct connection can reach the echo server.
SC_NOOPEN=$tmp/keys
C6_MAP=$tmp/map C6_NO6=/dev/null C6_LPORT=18499 C6_PORT0=18500
GV_C=0x00100000 GV_G=0x00200000
echo '192.0.2.2 2001:db8::2' > "$C6_MAP"
echo '192.0.1.2|auto|on|1||' > "$SC_MODES"
pd_devices(){ echo 192.0.1.2; }
pd_match(){ echo "ip saddr $1"; }
pd_mode(){ echo "$mode"; }
pd_state(){ echo on; }
dev_kind(){ echo i; }
gvn_ready(){ return 0; }
c6_active(){ return 0; }
sed -n '/^sc_rate_rule()$/,/^}/p' tools/root/usr/libexec/zapret2-luci/diag.sh > "$tmp/rules"
. "$tmp/rules"
for mode in auto on; do
    sc_apply || exit 1
    nft add element inet "$SC_T" scslow '{ 192.0.1.2 timeout 2m }' || exit 1
    nsenter -t ${pid[1]} -n python3 - "$mode" <<'PY' || exit 1
import socket, sys
try:
    s = socket.create_connection(('192.0.2.2',443),timeout=2)
except ConnectionRefusedError:
    assert sys.argv[1] == 'on'
else:
    assert sys.argv[1] == 'auto'
    s.sendall(b'trial')
    assert s.recv(16) == b'trial'
PY
done
echo 'PASS only automatic trials reach the cache directly through both hooks'
