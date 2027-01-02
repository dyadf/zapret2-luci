#!/bin/bash
set -eu
if [ "$1" != isolated ]; then
	for ver in 23.05.5 25.12.5; do
		for mode in full split lite; do
			unshare -n -p -f -m --propagation private bash "$0" isolated "$ver" "$mode" "$@"
		done
	done
	exit
fi
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
source "$(dirname "$0")/chroot-lib.sh"
root=$(mktemp -d /root/r192.XXXXXX)
trap 'umount_all "$root" && rm -rf "$root"' EXIT
tar xzf "$4/openwrt-$2-prepared.tar.gz" -C "$root"
mount_root "$root"
ip link set lo up
# The r192 installer expects the log directory to exist. Require a real upgrade.
mkdir -p "$root"/tmp/{old,new,lock,run,state,zapret2.d}
cp "$5"/*r192*{apk,ipk} "$root/tmp/old/"
case "$2" in 23.*) ext=ipk;; *) ext=apk;; esac
cp "$6"/*."$ext" "$root/tmp/new/"
if [ -n "${7:-}" ]; then cp -r "$7/${2%%.*}" "$root/tmp/feed"; fi
sed -n 's/^PKG_RELEASE:=//p' "$(dirname "$0")/../../Makefile" > "$root/tmp/new/release"
echo "Testing $2 $3"
chroot "$root" /bin/sh -es "$3" <<'SH'
mkdir -p /tmp/cache/apk
mode=$1
install_version() {
	cd "/tmp/$1"
	if command -v apk >/dev/null; then
		case "$mode" in
			full) set -- "$PWD"/luci-app-zapret2-[0-9]*.apk ;;
			lite) set -- "$PWD"/*lite-*.apk ;;
			split) set -- "$PWD"/*lite-*.apk "$PWD"/*tools-*.apk ;;
		esac
		apk add --no-network --allow-untrusted "$@"
	else
		case "$mode" in
			full) set -- ./luci-app-zapret2_*.ipk ;;
			lite) set -- ./*lite_*.ipk ;;
			split) set -- ./*lite_*.ipk ./*tools_*.ipk ;;
		esac
		opkg install "$@"
	fi
}
install_version old
if [ "$mode" = full ]; then test "$(cat /opt/zapret2/.zapret2-version)" = 1.0.8; fi
uci set zapret2.config.DEV_EXCLUDE=192.168.1.50
uci commit zapret2
mkdir -p /etc/zapret2-luci
cd /etc/zapret2-luci
umask 077
echo 'testOnly192key1234567890' > tg.wkey
printf 'one.test\ntwo.test\n' > tg.worker
echo 't.me' > tg.sites
sha256sum tg.worker tg.wkey tg.sites >/tmp/check
cd /tmp/new
if [ -d /tmp/feed ]; then
	if command -v stunnel; then exit 1; fi
	if command -v apk >/dev/null; then
		echo /tmp/feed/packages.adb >/etc/apk/repositories.d/local.list
	else
		echo 'src/gz local file:///tmp/feed' >/etc/opkg/customfeeds.conf
		mkdir -p /var/opkg-lists
		cp /tmp/feed/Packages.gz /var/opkg-lists/local
		cp /tmp/feed/Packages.sig /var/opkg-lists/local.sig
		cp /tmp/feed/feed.pub "/etc/opkg/keys/$(usign -F -p /tmp/feed/feed.pub)"
	fi
fi
install_version new
if [ "$mode" != lite ]; then
	command -v stunnel
	stunnel -version
	test -s /etc/ssl/certs/ca-certificates.crt
elif [ -d /tmp/feed ] && command -v stunnel; then exit 1
fi
for part in $(if [ "$mode" = split ]; then echo lite tools; else echo "$mode"; fi); do
	b=/tmp/zapret2-r192-$part.*
	test -f $b/verified
	tar xOzf $b/settings.tar.gz etc/zapret2-luci/tg.wkey | grep -qx testOnly192key1234567890
done
cd /etc/zapret2-luci
sha256sum -c /tmp/check
test "$(uci get zapret2.config.DEV_EXCLUDE)" = 192.168.1.50
grep -qx "$(cat /tmp/new/release)" /www/luci-static/resources/view/zapret2/build.txt
if [ "$mode" = full ]; then
 test "$(cat /opt/zapret2/.zapret2-version)" = 1.0.9
 echo "--filter-tcp=443 --lua-desync=wssize_fixer:wsize=1:scale=6" > /tmp/fix109
 /usr/libexec/zapret2-luci/check-opt.sh -t /tmp/fix109
fi
if [ "$mode" != lite ]; then
	t=/usr/libexec/zapret2-luci/tg.sh
	cmp tg.r192 tg.worker
	old=$(cat tg.wkey)
	$t upgraded
	router=$($t serverkey one.test)
	test "${#router}" = 64
	test "$router" = "$($t serverkey two.test)"
	test "$router" != "$old"
	! $t status | grep -q 'testOnly192'
	sed '/^case "\$1" in$/,$d' "$t" > /tmp/functions
	sh -e -c '
		. /tmp/functions
		mkdir -p /tmp/blobs
		echo data >/tmp/blobs/ext_test.bin
		echo "--lua-desync=test:arg=-#ext_test" | decl_fix /tmp/blobs | grep -Fx -- "--blob=ext_test:@/tmp/blobs/ext_test.bin"
		curl() {
			read -r header
			case "$*" in *"Host: one.test"*) host=one;; *"Host: new.test"*) host=new;; *) host=two;; esac
			case "$header" in
				"Authorization: Bearer $(cat tg.routerkey)")
					case "$host" in one) test -f /tmp/ready || return 1;; two) return 1;; esac ;;
				"url = \"https://two.test/$(cat tg.wkey)\"") ;;
				*) return 1 ;;
			esac
			printf "ok\n192.0.2.1\n"
		}
		test "$(tg_connect_key new.test)" = "$(cat tg.routerkey) 192.0.2.1 new.test"
		! tg_connect_key one.test
		touch /tmp/ready
		test "$(tg_connect_key one.test)" = "$(cat tg.routerkey) 192.0.2.1 one.test"
		test "$(cat tg.r192)" = two.test
		test "$(tg_connect_key two.test)" = "!$(cat tg.wkey) 192.0.2.1 two.test"
		test "$(tg_key_for one.test)" = "$(tg_key_for two.test)"
		TG_WKRUN=/tmp/mock-workers
		TG_WK=$TG_WKRUN
		TG_ARGS=/tmp/mock-args
		TG_UP=/dev/null
		TG_PREF=/dev/null
		TG_POOL=/tmp/mock-pool
		tg_wk_run() { :; }
		tg_tls_start() { :; }
		tg_alive() { test -s "$TG_ARGS"; }
		tg_stop() { echo restart >> /tmp/restarts; }
		tg_nft_down() { :; }
		sleep() { :; }
		mkdir -p /tmp/mock-bin
		printf "#!/bin/sh\nexit 0\n" > /tmp/mock-bin/start-stop-daemon
		chmod +x /tmp/mock-bin/start-stop-daemon
		PATH=/tmp/mock-bin:$PATH
		echo "one.test 127.77.0.1 oldkey one.test" > "$TG_WKRUN"
		tg_start
		tg_start
		test "$(wc -l < /tmp/restarts)" -eq 1
		echo "one.test 127.77.0.1 newkey one.test" > "$TG_WKRUN"
		tg_start
		test "$(wc -l < /tmp/restarts)" -eq 2
		! grep -q newkey "$TG_ARGS"
		echo "Shared router key and r192 transition PASS"
	' "$t"
	sh -e -c '
		. /tmp/functions
		TG_STAT=/tmp/sample; TG_PID=/tmp/sample.pid; TG_MONTH=/tmp/sample.month
		TG_SAVED=/tmp/checkpoint; TG_HIST=/tmp/sample.history
		: > "$TG_SAVED"
		echo 123 > "$TG_PID"
		echo "$(date +%s) 0 0 0 0 100 50" > "$TG_STAT"
		tg_sample
		test "$(cut -d" " -f2 "$TG_SAVED")" = 150
		rm "$TG_MONTH"
		echo "$(date +%s) 0 0 0 0 10 20" > "$TG_STAT"
		tg_sample
		tg_sample
		test "$(cut -d" " -f2 "$TG_MONTH")" = 180
		test "$(cut -d" " -f2 "$TG_SAVED")" = 150
		echo "Usage restore PASS"
	' "$t"
	sed -n '/^case "\$1" in$/,$p' "$t" > /tmp/dispatch
	sh -c '
		. /tmp/functions
		TG_ON=/tmp/mock-on; touch "$TG_ON"
		TG_WKRUN=/tmp/mock-run
		tg_stop() { :; }
		tg_connect_key() { echo ok; }
		tg_apply() { cmp "$TG_WK" /tmp/previous || return 1; touch /tmp/restored; }
		cp "$TG_WK" /tmp/previous
		set -- worker replacement.test
		. /tmp/dispatch
	' "$t" > /tmp/failed-apply 2>&1 && exit 1
	test -f /tmp/restored
	cmp tg.worker /tmp/previous
	grep -q "restored previous server list" /tmp/failed-apply
	echo "List rollback PASS"
	$t worker -
	test ! -s tg.r192
	$t upgraded
	test ! -s tg.r192
	test ! -e tg.wkey
	test "$(cat tg.routerkey)" = "$router"
fi
echo 'Upgrade PASS'
SH
