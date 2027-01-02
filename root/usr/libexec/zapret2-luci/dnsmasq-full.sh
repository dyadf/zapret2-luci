#!/bin/sh
# Run after the outer package manager releases its lock. Never remove the
# resolver until its replacement, dependencies and recovery package are local.
set -u
has_sets() {
	dnsmasq --version 2>/dev/null | grep -qiE '(^|[[:space:]])nftset([[:space:]]|$)'
}

has_sets && exit 0
[ -x /etc/init.d/dnsmasq ] && [ -s /etc/config/dhcp ] || exit 0
# Never change a resolver if procd cannot manage it (e.g. an offline image).
ubus -t 3 call service list '{"name":"dnsmasq"}' >/dev/null 2>&1 || exit 0
if command -v apk >/dev/null; then
	pm=apk
else
	pm=opkg
fi
# Serialize Lite and Full hooks. A dead owner must not block a later install.
lock=/tmp/zapret2.d/dnsmasq-install
if ! mkdir "$lock" 2>/dev/null; then
	owner=$(cat "$lock/pid" 2>/dev/null)
	case "$owner" in ''|*[!0-9]*) exit 0 ;; esac
	kill -0 "$owner" 2>/dev/null && exit 0
	rm -f "$lock/pid"
	rmdir "$lock" && mkdir "$lock" || exit 0
fi
echo $$ > "$lock/pid"
unlock() { rm -f "$lock/pid"; rmdir "$lock"; }
trap unlock EXIT
work=$(mktemp -d /tmp/z2-dns.XXXXXX) || exit 1
cd "$work" || exit 1
trap 'rm -rf "$work"; unlock' EXIT

prepare() {
	if [ "$pm" = apk ]; then
		grep -qx dnsmasq /etc/apk/world || return 1
		apk --wait 120 --cache-dir "$work" update &&
			apk --cache-dir "$work" cache download --latest dnsmasq &&
			test -s "$work"/dnsmasq-[0-9]*.apk
	else
		opkg status dnsmasq | grep -q '^Status: .* installed$' || return 1
		opkg list dnsmasq-full | grep -q '^dnsmasq-full ' || opkg update || return 1
		opkg download dnsmasq && opkg --cache "$work" --download-only install dnsmasq-full &&
			test -s ./dnsmasq_*.ipk && test -s ./dnsmasq-full_*.ipk
	fi
}

dns_ready() {
	/etc/init.d/dnsmasq running || return 1
	[ "$probe" = 0 ] || nslookup -type=A -timeout=3 localhost 127.0.0.1 >/dev/null 2>&1
}

restore_config() {
	local changed=0
	for path in /etc/config/dhcp /etc/dnsmasq.conf; do
		[ -f "${path##*/}.save" ] || continue
		cmp -s "${path##*/}.save" "$path" && continue
		changed=1
		cp -p "${path##*/}.save" "$path" || return 1
	done
	if [ "$enabled" = 0 ]; then /etc/init.d/dnsmasq disable; else /etc/init.d/dnsmasq enable; fi
	if [ "$running" = 0 ]; then /etc/init.d/dnsmasq stop; return 0; fi
	# Package hooks may already have started the replacement.
	if [ "$changed" = 0 ]; then
		for delay in 1 1; do dns_ready && return 0; sleep "$delay"; done
	fi
	/etc/init.d/dnsmasq restart || return 1
	for delay in 1 1 2 2; do sleep "$delay"; dns_ready && return 0; done
	return 1
}

install_full() {
	if [ "$pm" = apk ]; then
		# Retry interrupted predownloads only while the original resolver is intact.
		for delay in 5 15 0; do
			apk --wait 120 --cache-dir "$work" --cache-packages --cache-predownload add dnsmasq-full >apk-install.log 2>&1
			rc=$?
			cat apk-install.log
			[ "$rc" -ne 0 ] || return 0
			[ "$delay" -ne 0 ] &&
				grep -Eq 'Connection aborted|Connection timed out|wget: exited with error 4' apk-install.log &&
				grep -qx dnsmasq /etc/apk/world &&
				! has_sets || return 1
			echo "Retrying dnsmasq-full download in $delay seconds"
			sleep "$delay"
		done
	else
		opkg remove dnsmasq || return 1
		opkg --cache "$work" install dnsmasq-full
	fi
}

# apk simulation does not acquire the database lock. Use --wait on update.
if [ "$pm" = apk ]; then
	# Allow a following Tools install to acquire the lock after Lite.
	sleep 5
else
	for delay in 2 3 5 10 15 20 30 30; do
		sleep "$delay"
		opkg status dnsmasq >/dev/null 2>&1 && break
	done
fi
has_sets && exit 0
for delay in 5 15 0; do
	prepare && break
	[ "$delay" != 0 ] || { echo "Preparation failed, keeping dnsmasq"; exit 1; }
	echo "Retrying package preparation in $delay seconds"
	sleep "$delay"
	has_sets && exit 0
done
probe=0
nslookup -type=A -timeout=3 localhost 127.0.0.1 >/dev/null 2>&1 && probe=1
enabled=0
running=0
/etc/init.d/dnsmasq enabled && enabled=1
/etc/init.d/dnsmasq running && running=1
cp -p /etc/config/dhcp dhcp.save || exit 1
if [ -f /etc/dnsmasq.conf ]; then cp -p /etc/dnsmasq.conf dnsmasq.conf.save || exit 1; fi
if install_full && has_sets && restore_config; then
	echo "dnsmasq-full ready"
	exit 0
fi
echo "Replacement failed, restoring dnsmasq"
if [ "$pm" = apk ]; then
	apk --cache-dir "$work" del --no-network dnsmasq-full
else
	opkg remove dnsmasq-full
	opkg install ./dnsmasq_*.ipk
fi
restore_config || { trap unlock EXIT; echo "Recovery files in $work"; }
exit 1
