#!/bin/bash
set -eu
if [ "$1" != isolated ]; then exec unshare -n -m --propagation private bash "$0" isolated "$@"; fi
root=$2
bin=$3
ip link set lo up
ip addr add 149.154.167.51/32 dev lo
dir=$(mktemp -d)
source contrib/test/chroot-lib.sh
trap 'for id in $(jobs -pr); do kill "$id" 2>/dev/null || true; done; wait || true; umount_all "$dir" && rm -rf "$dir"' EXIT
mkdir -p "$dir"/{tmp,usr/bin,usr/lib/ucode,lib}
cp -a "$root"/lib/*.so* "$dir/lib/"
cp -a "$root"/usr/lib/*.so* "$dir/usr/lib/"
cp "$root"/usr/lib/ucode/{fs,socket}.so "$dir/usr/lib/ucode/"
cp "$root/usr/bin/"{ucode,curl} "$dir/usr/bin/"
mkdir -p "$dir/etc" "$dir/dev"
mount_root "$dir"
echo '127.0.0.1 localhost' > "$dir/etc/hosts"
cp "${TG_CLIENT:-tools/root/usr/share/zapret2-luci/tgws.uc}" "$dir/tmp/tgws.uc"
sed -n '/^tg_tls_alive()/,/^tg_wk_probe()/p' tools/root/usr/libexec/zapret2-luci/tg.sh | sed '$d' > "$dir/tls"
{
    sed -n '/^tg_wk_probe()/,/^}/p' tools/root/usr/libexec/zapret2-luci/tg.sh
    echo 'compare() {'
    sed -n '/^\s*compare)$/, /^\s*;;$/p' tools/root/usr/libexec/zapret2-luci/tg.sh | sed '1d;$d'
    echo '}'
} > "$dir/compare"
cd "$dir"
openssl req -x509 -newkey rsa:2048 -nodes -subj /CN=localhost -addext 'subjectAltName=DNS:localhost' -days 1 -keyout tls.key -out tls.crt 2>/dev/null
export TLS_CERT=$dir/tls.crt TLS_KEY=$dir/tls.key LISTEN=127.0.0.1:443 RELAY_KEY=$(openssl rand -hex 32)
if [ -n "${LEGACY:-}" ]; then
    export LISTEN=127.0.0.1:8443
    python3 - <<'OLD' &
import socket,ssl,os,threading,shutil
ctx=ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
ctx.load_cert_chain('tls.crt','tls.key')
def handle(conn):
    try: tls=ctx.wrap_socket(conn,server_side=True)
    except ssl.SSLError: return
    with tls as client:
        data=b''
        while b'\r\n\r\n' not in data:
            part=client.recv(4096)
            if not part: return
            data+=part
        assert data.startswith(b'GET /testOnly192key1234567890?h=') and b'Authorization:' not in data
        with ssl.create_default_context(cafile='tls.crt').wrap_socket(socket.create_connection(('127.0.0.1',8443)),server_hostname='localhost') as upstream:
            upstream.sendall(data.replace(b'/testOnly192key1234567890?',b'/relay?',1).replace(b'\r\nHost:',b'\r\nAuthorization: Bearer '+os.environ['RELAY_KEY'].encode()+b'\r\nHost:',1))
            def pump(a,b):
                while x:=a.recv(65536): b.sendall(x)
            threading.Thread(target=pump,args=(client,upstream),daemon=True).start()
            pump(upstream,client)
with socket.create_server(('127.0.0.1',443)) as s:
    while True: threading.Thread(target=handle,args=(s.accept()[0],),daemon=True).start()
OLD
fi
"$bin" &
python3 - <<'PY' &
import socketserver
class Echo(socketserver.BaseRequestHandler):
    def handle(self):
        while chunk:=self.request.recv(32768):
            self.request.sendall(chunk)
socketserver.ThreadingTCPServer(('149.154.167.51',443), Echo).serve_forever()
PY
TG_TLS=$dir/tunnel
TG_WKRUN=$dir/tmp/wk
TG_FIXIP=
echo "localhost 127.77.0.1 $RELAY_KEY localhost" > "$TG_WKRUN"
if [ -n "${LEGACY:-}" ]; then echo "localhost 127.77.0.1 !testOnly192key1234567890 localhost" > "$TG_WKRUN"; fi
source ./tls
export CURL_CA_BUNDLE="$dir/tls.crt"
export NO_PROXY=localhost,127.77.0.1
tg_wk_hosts() { echo localhost; }
tg_key_for() { echo "$RELAY_KEY"; }
sleep 1
export -f tg_wk_hosts tg_key_for
if [ -z "${BASELINE:-}${LEGACY:-}" ]; then
curl() { chroot "$dir" /usr/bin/curl --show-error "$@" --cacert /tls.crt; }
export dir
export -f curl
bash -c 'source ./compare; tg_wk_probe localhost "$RELAY_KEY" >/dev/null && compare' > result.txt
unset -f curl
result=$(cat result.txt)
echo "$result"
echo "$result" | awk -F'|' '$2==101 && $7>=32772 && $7<=32900 {ok=1} END {exit !ok}'
fi
stunnel() {
    sed -i "s|/etc/ssl/certs/ca-certificates.crt|$dir/tls.crt|;s/connect = localhost/connect = 127.0.0.1/;1i foreground = yes" "$1"
    stunnel4 "$1" 2> "$dir/log" &
}
tg_tls_start || { cat log; exit 1; }
chroot "$dir" /usr/bin/ucode /tmp/tgws.uc /tmp/stat L18482=2 Wf=/tmp/wk TLS &
relay_pid=$!
sleep 1
python3 - <<'PY'
import socket,os,time
data=bytes.fromhex('f61f54f9e92dff37c967aa9fb6de01178dcd9cc33c39b7e148b337494e86f1ec941ca9fb1e4a9035da1dbc9b10785b132ac50662f2c217e55abc9e2c49e70c7a')
with socket.create_connection(('127.0.0.1',18482),timeout=6) as s:
    start=time.monotonic()
    for i in range(256):
        s.sendall(data)
        got=b''
        while len(got)<len(data):
            part=s.recv(len(data)-len(got))
            if not part: break
            got+=part
        if got!=data:
            print(i,len(got),open('log').read()[-1500:],open('tmp/stat').read())
            raise AssertionError
        data=os.urandom(32768)
        time.sleep(.002)
print('elapsed_ms',round(1000*(time.monotonic()-start)))
print('OpenWrt -> stunnel -> WSS -> TCP echo PASS')
PY
sleep 5
awk '/VmHWM/ {print "peak_kib", $2; if ($2>32768) exit 1}' "/proc/$relay_pid/status"
grep '^quality localhost 1 1 ' tmp/stat
sed -e 's/checkHost = localhost/checkHost = invalid.test/' -e 's/18843/18844/' -e 's/tunnel.pid/bad.pid/' tunnel.conf > bad.conf
stunnel4 bad.conf 2> bad.log &
sleep 1
if curl -fsS --max-time 3 -H "Authorization: Bearer $RELAY_KEY" http://127.77.0.1:18844/relay 2>/dev/null; then exit 1; fi
grep -iE 'subject checks failed|certificate verify failed|rejected' bad.log
echo 'Certificate rejection PASS'
