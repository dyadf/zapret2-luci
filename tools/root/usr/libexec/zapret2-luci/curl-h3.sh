#!/bin/sh

EXE_DIR=$(cd "$(dirname "$0")" 2>/dev/null || exit 1; pwd)
[ -f "$EXE_DIR/comfunc.sh" ] || { echo "ERROR: file $EXE_DIR/comfunc.sh not found!"; exit 1; }
. $EXE_DIR/comfunc.sh

H3_API=
H3_XZDEC_DIR=
H3_XZDEC_BIN=
H3_UNXZ=
H3_PKG_ADD=
[ -f /etc/zapret2-luci/curlh3.test ] && . /etc/zapret2-luci/curlh3.test
API=${H3_API:-https://api.github.com/repos/stunnel/static-curl/releases/latest}
LOG=/tmp/zapret2.d/curlh3.log
PID=/tmp/zapret2.d/curlh3.pid
WORK=/tmp/zapret2.d/curlh3.d
NEED_KB=16384

die() { echo "ERROR: $*"; exit 2; }

busy() { [ -f $PID ] && kill -0 "$( cat $PID 2>/dev/null )" 2>/dev/null; }

asset_arch()
{
	local a
	a=$( get_cpu_arch )
	[ "$a" = "__unknown__" ] && a=$( uname -m )
	case "$a" in
		aarch64*|arm64*)               echo aarch64 ;;
		arm_cortex-a*|arm_mpcore*|armv7*) echo armv7 ;;
		arm_*|armv5*|armv6*)           echo armv5 ;;
		mips64el*)                     echo mips64el ;;
		mips64*)                       echo mips64 ;;
		mipsel*)                       echo mipsel ;;
		mips*)                         echo mips ;;
		x86_64*)                       echo x86_64 ;;
		i386*|i486*|i586*|i686*)       echo i686 ;;
		riscv64*)                      echo riscv64 ;;
		loongarch64*)                  echo loongarch64 ;;
		powerpc64*)                    echo unsupported ;;
		powerpc*)                      echo powerpc ;;
		*)                             echo unsupported ;;
	esac
}

XZDEC_DIR=${H3_XZDEC_DIR:-/usr/share/zapret2-luci/xzdec}
XZDEC_BIN=${H3_XZDEC_BIN:-/opt/zapret2-luci/xzdec}

xzdec_works() { [ "$( "$1" < "$XZDEC_DIR/test.xz" 2>/dev/null )" = "xz ok" ]; }

unxz_setup()
{
	local n f t
	[ -s "$XZDEC_DIR/test.xz" ] && [ -s "$XZDEC_DIR/order" ] || return 1
	[ -x "$XZDEC_BIN" ] && xzdec_works "$XZDEC_BIN" && return 0
	mkdir -p "${XZDEC_BIN%/*}" || return 1
	t=$XZDEC_BIN.new
	for n in $( cat "$XZDEC_DIR/order" ); do
		f=$XZDEC_DIR/xzdec.$n
		[ -s "$f" ] || continue
		cp -f "$f" "$t" && chmod 755 "$t" || return 1
		if xzdec_works "$t"; then
			mv -f "$t" "$XZDEC_BIN"
			echo "xz unpacker for $n: $XZDEC_BIN"
			return 0
		fi
	done
	rm -f "$t"
	return 1
}

unxz_cmd()
{
	[ -n "$H3_UNXZ" ] && { echo "$H3_UNXZ"; return 0; }
	if command -v xzcat >/dev/null 2>&1; then echo "xzcat"
	elif command -v xz >/dev/null 2>&1; then echo "xz -dc"
	elif command -v xzdec >/dev/null 2>&1; then echo "xzdec"
	elif command -v unxz >/dev/null 2>&1; then echo "unxz -c"
	elif [ -x "$XZDEC_BIN" ]; then echo "$XZDEC_BIN"
	else return 1
	fi
}

install_unxz()
{
	echo "no xz unpacker on the router: installing xzdec from the OpenWrt packages"
	if [ -n "$H3_PKG_ADD" ]; then
		$H3_PKG_ADD xzdec
	elif command -v apk >/dev/null 2>&1; then
		apk add xzdec || { apk update >/dev/null 2>&1 && apk add xzdec; }
	elif command -v opkg >/dev/null 2>&1; then
		opkg install xzdec || { opkg update >/dev/null 2>&1 && opkg install xzdec; }
	else
		return 1
	fi
}

free_kb() { df -k "$( dirname "$CURL_H3_BIN" )" 2>/dev/null | awk 'NR == 2 { print $4 }'; }

has_http3() { "$1" -V 2>/dev/null | grep -q '^Features:.*HTTP3'; }

do_install()
{
	local arch json tag name url digest sum dec got
	arch=$( asset_arch )
	[ "$arch" = unsupported ] && die "no build of stunnel/static-curl for this CPU ($( get_cpu_arch ))"
	unxz_cmd >/dev/null || unxz_setup
	if ! dec=$( unxz_cmd ); then
		install_unxz
		dec=$( unxz_cmd ) || die "cannot install the xz unpacker (xzdec) from the OpenWrt packages: no connection to the package server?"
		echo "xz unpacker installed"
	fi
	mkdir -p "$( dirname "$CURL_H3_BIN" )" || die "cannot create $( dirname "$CURL_H3_BIN" )"
	got=$( free_kb )
	[ -n "$got" ] && [ "$got" -lt $NEED_KB ] && die "not enough space: $got KB free, about $NEED_KB KB needed"
	rm -rf $WORK; mkdir -p $WORK || die "cannot create $WORK"
	echo "release: $API"
	curl -fsL --max-time 60 -H "Accept: application/vnd.github+json" -A "luci-app-zapret2" "$API" -o $WORK/release.json ||
		die "cannot read the release list"
	tag=$( jsonfilter -i $WORK/release.json -e '@.tag_name' )
	[ -n "$tag" ] || die "no release found"
	name="curl-linux-$arch-musl-$tag.tar.xz"
	url=$( jsonfilter -i $WORK/release.json -e "@.assets[@.name='$name'].browser_download_url" )
	digest=$( jsonfilter -i $WORK/release.json -e "@.assets[@.name='$name'].digest" )
	[ -n "$url" ] || die "release $tag has no $name"
	case "$digest" in
		sha256:*) digest=${digest#sha256:} ;;
		*) die "GitHub gives no SHA-256 for $name: not installed" ;;
	esac
	echo "downloading $name"
	curl -fsL --max-time 300 -A "luci-app-zapret2" "$url" -o $WORK/a.tar.xz || die "download failed"
	sum=$( sha256sum $WORK/a.tar.xz | cut -d' ' -f1 )
	[ "$sum" = "$digest" ] || die "SHA-256 mismatch: $sum, GitHub says $digest - not installed"
	echo "SHA-256 of the archive matches GitHub: $sum"
	( cd $WORK && $dec < a.tar.xz | tar -xf - ) || die "cannot unpack $name"
	[ -f $WORK/curl ] || die "no curl in $name"
	if [ -f $WORK/SHA256SUMS ]; then
		sum=$( sha256sum $WORK/curl | cut -d' ' -f1 )
		grep -q "^$sum[[:blank:]][[:blank:]]*\**curl\$" $WORK/SHA256SUMS ||
			die "the curl binary does not match the SHA256SUMS of the archive - not installed"
		echo "SHA-256 of the binary matches SHA256SUMS"
	fi
	chmod 755 $WORK/curl
	has_http3 $WORK/curl || die "this curl does not run here or has no HTTP/3 - not installed"
	mv -f $WORK/curl "$CURL_H3_BIN" || die "cannot write $CURL_H3_BIN"
	echo "$tag" > "$CURL_H3_BIN.version"
	rm -rf $WORK
	echo "installed: $( "$CURL_H3_BIN" -V | head -n 1 )"
	zap_log "curl with HTTP/3 installed: $name"
}

case "$1" in
	ensure)
		if [ "${CURLH3_AUTO_INSTALL:-1}" = 0 ]; then
			echo "HTTP/3 curl setup disabled"
		elif has_http3 curl || { [ -x "$CURL_H3_BIN" ] && has_http3 "$CURL_H3_BIN"; }; then
			echo "HTTP/3 curl is ready"
		elif busy; then
			echo "HTTP/3 curl setup is already running"
		else
			rm -f "$PID"
			: > "$LOG"
			start-stop-daemon -S -b -m -p "$PID" -x /bin/sh -- -c \
				"CURLH3_JOB=1 '$EXE_DIR/curl-h3.sh' _install >> '$LOG' 2>&1; echo \$? > '$LOG.rc'" || die "cannot start HTTP/3 curl setup"
			echo "HTTP/3 curl setup started"
		fi
		;;
	status)
		if [ -x "$CURL_H3_BIN" ] && has_http3 "$CURL_H3_BIN"; then
			echo "INSTALLED=1"
			echo "VERSION=$( "$CURL_H3_BIN" -V | head -n 1 | cut -d' ' -f2 )"
		else
			echo "INSTALLED=0"
		fi
		has_http3 curl && echo "SYS_HTTP3=1" || echo "SYS_HTTP3=0"
		[ -n "$( curl_h3 )" ] && echo "HTTP3=1" || echo "HTTP3=0"
		echo "ARCH=$( asset_arch )"
		unxz_cmd >/dev/null && echo "UNXZ=1" || echo "UNXZ=0"
		echo "FREE_KB=$( free_kb )"
		echo "PATH=$CURL_H3_BIN"
		busy && echo "BUSY=1" || echo "BUSY=0"
		[ -f $LOG ] && echo "LAST=$( tail -n 1 $LOG )"
		[ -f $LOG.rc ] && echo "RC=$( cat $LOG.rc )"
		;;
	install)
		busy && die "the download is already running"
		: > $LOG
		start-stop-daemon -S -b -m -p $PID -x /bin/sh -- -c \
			"CURLH3_JOB=1 '$EXE_DIR/curl-h3.sh' _install >> $LOG 2>&1; echo \$? > $LOG.rc" || die "cannot start"
		echo "download started"
		;;
	_install)
		[ "$CURLH3_JOB" = 1 ] || die "internal command"
		rm -f $LOG.rc
		do_install
		;;
	unxz-setup)
		unxz_setup || die "no shipped xz unpacker runs on this CPU ($( get_cpu_arch ))"
		;;
	remove)
		busy && die "the download is running"
		rm -f "$CURL_H3_BIN" "$CURL_H3_BIN.version" $LOG $LOG.rc
		zap_log "curl with HTTP/3 removed"
		echo "removed"
		;;
	*)
		die "usage: curl-h3.sh status | auto | install | remove"
		;;
esac
exit 0
