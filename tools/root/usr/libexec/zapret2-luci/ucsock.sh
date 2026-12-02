#!/bin/sh
DIR=${UCSOCK_DIR:-/usr/share/zapret2-luci/ucode-socket}
LOG=/tmp/zapret2.d/ucsock.log
PID=/tmp/zapret2.d/ucsock.pid
TRIES=${UCSOCK_TRIES:-200}

have() { ucode -l socket -e 'exit(0)' >/dev/null 2>&1; }

pick()
{
	local DISTRIB_RELEASE DISTRIB_ARCH
	. ${UCSOCK_RELEASE:-/etc/openwrt_release} 2>/dev/null
	rel=${DISTRIB_RELEASE%.*}
	arch=$DISTRIB_ARCH
	if command -v apk >/dev/null 2>&1; then ext=apk; else ext=ipk; fi
	name=$rel/$arch.$ext
	f=$DIR/$name
}

sum_ok()
{
	local want got
	want=$( awk -v n="$name" '$2 == n { print $1 }' "$DIR/SHA256SUMS" 2>/dev/null )
	got=$( sha256sum "$f" 2>/dev/null | cut -d' ' -f1 )
	[ -n "$want" ] && [ "$want" = "$got" ]
}

do_status()
{
	pick
	if have; then echo ok
	elif [ -f "$f" ]; then echo "missing $rel $arch"
	else echo "unavailable $rel $arch"; fi
}

do_install()
{
	local n=0 out rc
	have && { echo "ok: the socket module is there"; return 0; }
	pick
	[ -f "$f" ] || { echo "unavailable: no package for $rel $arch (OpenWrt 24.10 and 25.12 only)"; return 1; }
	sum_ok || { echo "refused: $name does not match SHA256SUMS"; return 1; }
	while :; do
		if [ $ext = apk ]; then out=$( apk add --allow-untrusted --no-network "$f" 2>&1 ); rc=$?
		else out=$( opkg install "$f" 2>&1 ); rc=$?; fi
		[ $rc = 0 ] && break
		case "$out" in
			*[Ll]ock*) ;;
			*) echo "failed: $out"; return 1 ;;
		esac
		n=$(( n + 1 ))
		[ $n -ge $TRIES ] && { echo "failed: the package manager stayed busy"; return 1; }
		sleep 3
	done
	have || { echo "failed: installed, but ucode does not load the module"; return 1; }
	echo "ok: installed $name"
}

case "$1" in
	status) do_status ;;
	install) do_install ;;
	bg)
		have && exit 0
		start-stop-daemon -S -b -m -p $PID -x /bin/sh -- -c "sleep 2; $0 install > $LOG 2>&1; rm -f $PID"
		;;
	*) echo "usage: $0 status|install|bg"; exit 2 ;;
esac
