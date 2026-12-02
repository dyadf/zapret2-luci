#!/bin/bash
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
PKG_DIR=$(cd "$HERE/../.." && pwd)
CACHE="$HERE/cache"
VER=25.12.5
WORK=${WORK:-/root/owrt-luci}
D=$WORK/root
PORT=${PORT:-8081}

stop_all()
{
	for p in uhttpd rpcd ubusd; do pkill -f "$D.*$p|^/usr/sbin/$p|^/sbin/$p" 2>/dev/null || true; done
	pkill -f "mirror.py" 2>/dev/null || true
	umount_all "$D"
}

[ "$(id -u)" = 0 ] || { echo "must run as root"; exit 1; }
. "$HERE/chroot-lib.sh"
if [ "$1" = stop ]; then stop_all; echo stopped; exit 0; fi

stop_all || exit 1
rm -rf --one-file-system "$D"; mkdir -p "$D"
tar xzf "$CACHE/openwrt-$VER-rootfs.tar.gz" -C "$D"
mount_root "$D"
mkdir -p "$D/tmp/lock" "$D/tmp/run" "$D/tmp/state" "$D/var/run/ubus" 2>/dev/null || true
rm -f "$D/etc/resolv.conf"; cp /etc/resolv.conf "$D/etc/resolv.conf"
for f in "$D"/etc/apk/repositories.d/*; do sed -i 's#https://#http://#g' "$f"; done
ok=0
for try in 1 2 3 4; do   # the WSL network is flaky behind VPN clients
	chroot "$D" /bin/sh -c 'apk update >/dev/null 2>&1; apk upgrade >/tmp/apk-up.log 2>&1; apk add luci uhttpd-mod-ubus uhttpd-mod-ucode rpcd-mod-file rpcd-mod-luci curl unzip jshn >/tmp/apk.log 2>&1' && { ok=1; break; }
	sleep 3
done
[ $ok = 1 ] || { tail "$D/tmp/apk.log"; exit 1; }
mkdir -p "$D/tmp/pkg"; cp "$PKG_DIR"/dist/*.apk "$D/tmp/pkg/"
[ -n "$LIVE_H3" ] || { mkdir -p "$D/etc/zapret2-luci" && : > "$D/etc/zapret2-luci/fastfail.byhand"; }
chroot "$D" /bin/sh -c 'apk add --allow-untrusted /tmp/pkg/luci-app-zapret2-[0-9]*.apk >/dev/null 2>&1'

python3 "$HERE/mirror.py" "$CACHE" >/tmp/zapret2-mirror.log 2>&1 &
sleep 1
chroot "$D" /bin/sh -c 'mkdir -p /etc/zapret2-luci; printf "%s\n" GH_API=http://127.0.0.1:8099 GH_RAW=http://127.0.0.1:8099/raw > /etc/zapret2-luci/update.test; /usr/libexec/zapret2-luci/update-pkg.sh -u @ >/tmp/inst.log 2>&1; tail -n 1 /tmp/inst.log'
chroot "$D" /bin/sh -c 'for s in /etc/uci-defaults/*; do (. "$s") >/dev/null 2>&1 && rm -f "$s"; done; /usr/libexec/zapret2-luci/renew-cfg.sh sync >/dev/null 2>&1'

PW=$(head -c 12 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c 12)
echo "$PW" > "$WORK/password"; chmod 600 "$WORK/password"
chroot "$D" /bin/sh -c "printf '%s\n%s\n' '$PW' '$PW' | passwd root >/dev/null 2>&1"

mkdir -p "$D/usr/libexec/rpcd"
cat > "$D/usr/libexec/rpcd/system" <<'EOS'
#!/bin/sh
case "$1" in
	list) echo '{ "board": {}, "info": {} }' ;;
	call) case "$2" in
		board) echo '{ "hostname": "luci-test", "model": "chroot x86-64", "board_name": "chroot", "kernel": "'"$(uname -r)"'", "release": { "distribution": "OpenWrt", "version": "25.12.5", "revision": "test", "target": "x86/64", "description": "OpenWrt 25.12.5 chroot" } }' ;;
		info)  echo '{ "uptime": 100, "localtime": '"$(date +%s)"', "load": [0,0,0], "memory": { "total": 1073741824, "free": 536870912, "shared": 0, "buffered": 0, "available": 536870912, "cached": 0 }, "root": {}, "tmp": {}, "swap": { "total": 0, "free": 0 } }' ;;
	esac ;;
esac
EOS
cat > "$D/usr/libexec/rpcd/service" <<'EOS'
#!/bin/sh
case "$1" in
	list) echo '{ "list": { "name": "String", "verbose": "Boolean" } }' ;;
	call) cat >/dev/null; echo '{}' ;;
esac
EOS
chmod 755 "$D/usr/libexec/rpcd/system" "$D/usr/libexec/rpcd/service"

H="$D/usr/share/ucode/luci/template/themes/bootstrap/header.ut"
if [ -f "$H" ] && ! grep -q 'zapret2-test-raf' "$H"; then
	sed -i '0,/<script src="{{ dispatcher.build_url(/s//<script>\/* zapret2-test-raf *\/ window.requestAnimationFrame = function(f) { return setTimeout(function() { f(performance.now()); }, 16); }; window.cancelAnimationFrame = clearTimeout;<\/script>\n\t\t<script src="{{ dispatcher.build_url(/' "$H"
fi

setsid chroot "$D" /sbin/ubusd > /dev/null 2>&1 < /dev/null &
sleep 1
setsid chroot "$D" /sbin/rpcd -s /var/run/ubus/ubus.sock -t 30 > /dev/null 2>&1 < /dev/null &
sleep 1
setsid chroot "$D" /usr/sbin/uhttpd -f -p 0.0.0.0:$PORT -h /www -x /cgi-bin -u /ubus -U /var/run/ubus/ubus.sock 	-t 60 -T 30 -o /cgi-bin/luci -O /usr/share/ucode/luci/uhttpd.uc > "$WORK/uhttpd.log" 2>&1 < /dev/null &
sleep 1
curl -s -o /dev/null -w "luci http %{http_code}\n" "http://127.0.0.1:$PORT/cgi-bin/luci/"
echo "user root, password in $WORK/password"
