#!/bin/bash
set -e

HERE=$(cd "$(dirname "$0")" && pwd)
PKG_DIR=$(cd "$HERE/../.." && pwd)
DIST="$PKG_DIR/dist"
CACHE="$HERE/cache"
WORK=${WORK:-/root/owrt-test}

[ "$(id -u)" = 0 ] || { echo "must run as root (chroot)"; exit 1; }
ls "$DIST"/*.ipk "$DIST"/*.apk >/dev/null 2>&1 || {
	echo "build the packages first: contrib/build-ipk.py and contrib/build-sdk.sh"; exit 1; }

mkdir -p "$CACHE/assets"
if [ ! -f "$CACHE/releases.json" ]; then
	echo ">>> fetching release metadata"
	curl -fsL -H "Accept: application/vnd.github+json" \
	     "https://api.github.com/repos/bol-van/zapret2/releases?per_page=3" \
	     -o "$CACHE/releases.json"
fi
TAG=$(sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p' "$CACHE/releases.json" | head -1)
for a in "zapret2-$TAG-openwrt-embedded.tar.gz" sha256sum.txt; do
	[ -f "$CACHE/assets/$a" ] || {
		echo ">>> fetching $a"
		curl -fL --progress-bar \
		     "https://github.com/bol-van/zapret2/releases/download/$TAG/$a" \
		     -o "$CACHE/assets/$a"
	}
done

if [ ! -s "$CACHE/changes.txt" ]; then
	echo ">>> fetching changes.txt of $TAG"
	curl -fsL "https://raw.githubusercontent.com/bol-van/zapret2/$TAG/docs/changes.txt" -o "$CACHE/changes.txt" ||
		cp "$PKG_DIR/../zapret2/docs/changes.txt" "$CACHE/changes.txt"
fi

. "$HERE/chroot-lib.sh"

prepare_root()
{
	VER=$1
	PM=$2
	DIR="$WORK/$VER"
	URL="https://downloads.openwrt.org/releases/$VER/targets/x86/64/openwrt-$VER-x86-64-rootfs.tar.gz"
	TAR="$CACHE/openwrt-$VER-rootfs.tar.gz"
	PREP="$CACHE/openwrt-$VER-prepared.tar.gz"

	umount_all "$DIR" || exit 1
	rm -rf --one-file-system "$DIR"; mkdir -p "$DIR"
	if [ -s "$PREP" ]; then
		tar xzf "$PREP" -C "$DIR"
	else
		[ -f "$TAR" ] || { echo ">>> fetching OpenWrt $VER rootfs"; curl -fL --progress-bar "$URL" -o "$TAR"; }
		tar xzf "$TAR" -C "$DIR"
	fi
	mount_root "$DIR"
	mkdir -p "$DIR/tmp/lock" "$DIR/tmp/run" "$DIR/tmp/state"
	mkdir -p "$DIR/etc/zapret2-luci"
	echo 'CURLH3_AUTO_INSTALL=0' > "$DIR/etc/zapret2-luci/curlh3.test"
	rm -f "$DIR/etc/resolv.conf"; cp /etc/resolv.conf "$DIR/etc/resolv.conf"
	[ -s "$PREP" ] && chroot "$DIR" /bin/sh -c 'command -v stunnel && test -s /etc/ssl/certs/ca-certificates.crt' && return 0

	# Both release rootfs images include a CA bundle. Keep the signed HTTPS feeds.
	mkdir -p "$DIR/etc/zapret2-luci" "$DIR/tmp/apk-cache"
	: > "$DIR/etc/zapret2-luci/fastfail.byhand"
	local try ready= log="$WORK/dependencies.$VER.log"
	for try in 1 2 3 4 5 6; do
		# Run the installer in a conditional so errexit cannot bypass the retry.
		if chroot "$DIR" /bin/sh -c '
			if [ "$1" = apk ]; then
				apk --wait 120 update &&
				apk --wait 120 --cache-dir /tmp/apk-cache --cache-packages --cache-predownload add curl unzip jshn kmod-nft-queue stunnel ca-bundle &&
				apk info -e kmod-nft-queue
			else
				opkg update && opkg install curl unzip jshn kmod-nft-queue stunnel ca-bundle &&
				opkg status kmod-nft-queue | grep -q installed
			fi && command -v stunnel && test -s /etc/ssl/certs/ca-certificates.crt &&
				command -v curl && command -v unzip && test -f /usr/share/libubox/jshn.sh
		' sh "$PM" > "$log" 2>&1; then
			ready=1
			break
		fi
		echo ">>> $VER dependency installation failed (attempt $try of 6)"
		tail -12 "$log"
		[ "$try" = 6 ] || sleep 5
	done
	if [ -z "$ready" ]; then
		umount_all "$DIR" || true
		return 1
	fi
	tar czf "$PREP.part" -C "$DIR" --exclude=./proc --exclude=./sys --exclude=./dev --exclude=./tmp . &&
		mv -f "$PREP.part" "$PREP"
	mkdir -p "$DIR/proc" "$DIR/sys" "$DIR/dev" "$DIR/tmp"
}

run_one()
{
	prepare_root "$1" "$2"
	mkdir -p "$DIR/tmp/pkg"
	cp "$DIST"/* "$DIR/tmp/pkg/"
	cp "$PKG_DIR/dist-sig/test.pub" "$DIR/tmp/su-test.pub" 2>/dev/null || true
	cp "$HERE/suite.sh" "$DIR/tmp/suite.sh"
	cp "$HERE/fixtures/h3-xz.tar.xz" "$DIR/tmp/"
	echo
	echo "############################ OpenWrt $VER / $PM ############################"
	RC=0
	HERE="$HERE" CACHE="$CACHE" DIR="$DIR" PM="$PM" VER="$VER" SUITE_ONLY="$SUITE_ONLY" unshare -n -p -f -m --propagation private bash -c '
		umount -l "$DIR/proc" 2>/dev/null; mount -t proc proc "$DIR/proc"
		ip link set lo up
		python3 "$HERE/mirror.py" "$CACHE" > /tmp/zapret2-mirror.$VER.log 2>&1 &
		MP=$!
		python3 "$HERE/https_stub.py" /tmp/zapret2-stub.crt /tmp/zapret2-stub.key > /tmp/zapret2-stub.$VER.log 2>&1 &
		SP=$!
		python3 "$HERE/voice_stub.py" > /tmp/zapret2-voice.$VER.log 2>&1 &
		VP=$!
		ok=
		for i in $(seq 1 100); do
			curl -sf -o /dev/null --max-time 1 http://127.0.0.1:8099/releases/latest && { ok=1; break; }
			sleep 0.3
		done
		[ -n "$ok" ] || echo "  !!! the mirror on 127.0.0.1:8099 does not answer (log: /tmp/zapret2-mirror.$VER.log)"
		# Give package post-install scripts a real, private bus in each PID namespace.
		chroot "$DIR" /bin/mkdir -p /var/run/ubus || exit 1
		chroot "$DIR" /sbin/ubusd &
		BUS=$!
		for i in $(seq 1 50); do
			chroot "$DIR" /bin/ubus list >/dev/null 2>&1 && break
			sleep 0.1
		done
		chroot "$DIR" /bin/ubus list >/dev/null || exit 1
		SUITE_ONLY="$SUITE_ONLY" chroot "$DIR" /bin/sh /tmp/suite.sh "$PM"
		rc=$?
		kill $MP $SP $VP $BUS 2>/dev/null
		exit $rc' || RC=$?

	umount_all "$DIR" || RC=1
	return $RC
}

modprobe -a nfnetlink_queue nft_queue nft_ct nft_fib nft_fib_inet nft_fib_ipv4 nft_fib_ipv6 2>/dev/null || true
if [ ! -s /tmp/zapret2-stub.crt ]; then
	openssl req -x509 -newkey rsa:2048 -nodes -subj /CN=at.test -days 30 \
		-keyout /tmp/zapret2-stub.key -out /tmp/zapret2-stub.crt >/dev/null 2>&1
fi

FAILED=0
if [ -n "$1" ]; then
	run_one "$1" "$2"
else
	mkdir -p "$WORK"
	run_one 25.12.5 apk  > "$WORK/suite.25.log" 2>&1 &
	P1=$!
	run_one 23.05.5 opkg > "$WORK/suite.23.log" 2>&1 &
	P2=$!
	wait $P1 || FAILED=1
	wait $P2 || FAILED=1
	cat "$WORK/suite.25.log" "$WORK/suite.23.log"
fi
exit $FAILED
