#!/bin/sh

set -u

EXE_DIR=$(cd "$(dirname "$0")" 2>/dev/null || exit 1; pwd)
say() { printf '%s\n' "$*"; }
fail() { say "ERROR: $*"; exit 1; }
LOG=/tmp/zapret2.d/encrypted-dns.log
PID=/tmp/zapret2.d/encrypted-dns.pid
SERVER_LIST=/usr/share/zapret2-luci/dns-resolvers.tsv
BACKUP=/tmp/zapret2.d/encrypted-dns-backup
DNS_TEST_DOMAINS="example.com youtube.com discord.com t.me"

busy() { [ -f "$PID" ] && kill -0 "$(cat "$PID" 2>/dev/null)" 2>/dev/null; }

installed()
{
	if command -v apk >/dev/null 2>&1; then
		apk info -e "$1" >/dev/null 2>&1
	else
		opkg status "$1" 2>/dev/null | grep -q '^Status: .* installed'
	fi
}

install_packages()
{
	if command -v apk >/dev/null 2>&1; then
		apk update >/dev/null 2>&1 || :
		apk add "$@"
	elif command -v opkg >/dev/null 2>&1; then
		opkg update >/dev/null 2>&1 || :
		opkg install "$@"
	else
		fail "no supported OpenWrt package manager found"
	fi
}

probe_doh()
{
	local host ip url query answer metadata size
	host=$1; ip=$2; url=$3
	query=/tmp/zapret2.d/doh-query.$$
	answer=/tmp/zapret2.d/doh-answer.$$
	mkdir -p /tmp/zapret2.d || return 1
	printf '\000\001\001\000\000\001\000\000\000\000\000\000\007example\003com\000\000\001\000\001' > "$query" || return 1
	metadata=$(curl -fsS --max-time 7 --resolve "$host:443:$ip" \
		-H 'accept: application/dns-message' -H 'content-type: application/dns-message' \
		--data-binary "@$query" "https://$host$url" -o "$answer" \
		-w '%{http_code}|%{content_type}' 2>/dev/null) || {
		rm -f "$query" "$answer"
		return 1
	}
	size=$(wc -c < "$answer" 2>/dev/null)
	rm -f "$query" "$answer"
	[ "$metadata" = '200|application/dns-message' ] && [ "${size:-0}" -gt 12 ]
}

probe_dot()
{
	local host ip elapsed
	host=$1; ip=$2
	elapsed=$(curl -sS -o /dev/null --max-time 6 --connect-to "$host:853:$ip:853" \
		-w '%{time_appconnect}' "https://$host:853/" 2>/dev/null)
	awk -v t="$elapsed" 'BEGIN { sub(",", ".", t); exit !(t + 0 > 0) }'
}

configure_doh()
{
	local name host ip path section stale
	name=$1; host=$2; ip=$3; path=$4
	[ -f /etc/config/https-dns-proxy ] || : > /etc/config/https-dns-proxy || return 1
	uci -q get https-dns-proxy.config >/dev/null 2>&1 || uci set https-dns-proxy.config=main || return 1
	uci -q del_list 'dhcp.@dnsmasq[0].server=127.0.0.1#5453' || :
	for stale in $(uci -q get 'dhcp.@dnsmasq[0].doh_server' 2>/dev/null); do
		uci -q del_list "dhcp.@dnsmasq[0].server=$stale" || :
	done
	uci -q delete 'dhcp.@dnsmasq[0].doh_server' || :
	uci set https-dns-proxy.config.force_dns='1' || return 1
	uci set https-dns-proxy.config.dnsmasq_config_update='*' || return 1
	while uci -q get 'https-dns-proxy.@https-dns-proxy[0]' >/dev/null 2>&1; do
		uci delete 'https-dns-proxy.@https-dns-proxy[0]' || return 1
	done
	section=$(uci add https-dns-proxy https-dns-proxy) || return 1
	uci set "https-dns-proxy.$section.bootstrap_dns=$ip" || return 1
	uci set "https-dns-proxy.$section.resolver_url=https://$host$path" || return 1
	uci set "https-dns-proxy.$section.listen_port=5053" || return 1
	uci commit https-dns-proxy || return 1
	/etc/init.d/https-dns-proxy restart
}

configure_dot()
{
	local host ip
	host=$1; ip=$2
	[ -f /etc/config/stubby ] || : > /etc/config/stubby || return 1
	uci -q get stubby.global >/dev/null 2>&1 || uci set stubby.global=stubby || return 1
	uci set stubby.global.tls_authentication='1' || return 1
	uci -q delete stubby.global.listen_address || :
	uci add_list stubby.global.listen_address='127.0.0.1@5453' || return 1
	while uci -q get 'stubby.@resolver[0]' >/dev/null 2>&1; do
		uci delete 'stubby.@resolver[0]' || return 1
	done
	local section
	section=$(uci add stubby resolver) || return 1
	uci set "stubby.$section.address=$ip" || return 1
	uci set "stubby.$section.tls_auth_name=$host" || return 1
	uci commit stubby || return 1
	/etc/init.d/stubby restart || return 1
	uci -q get 'dhcp.@dnsmasq[0]' >/dev/null || return 1
	uci -q delete 'dhcp.@dnsmasq[0].server' || :
	uci -q delete 'dhcp.@dnsmasq[0].doh_server' || :
	uci -q delete 'dhcp.@dnsmasq[0].doh_backup_server' || :
	uci -q delete 'dhcp.@dnsmasq[0].doh_backup_noresolv' || :
	uci add_list 'dhcp.@dnsmasq[0].server=127.0.0.1#5453' || return 1
	uci set 'dhcp.@dnsmasq[0].noresolv=1' || return 1
	uci commit dhcp && /etc/init.d/dnsmasq restart
}

verify_dns()
{
	local domain attempt answer found
	for domain in $DNS_TEST_DOMAINS; do
		found=
		for attempt in 1 2 3; do
			answer=$(nslookup "$domain" 127.0.0.1 2>/dev/null)
			if printf '%s\n' "$answer" | awk '
			function ipv4(value) { return value ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ }
			/^[[:space:]]*Name:/ { in_answer = 1; next }
			in_answer && $1 == "Address:" && ipv4($2) { found = 1 }
			in_answer && $1 == "Address" && (ipv4($2) || ($2 ~ /^[0-9]+:$/ && ipv4($3))) { found = 1 }
			END { exit !found }
			'; then
				found=1
				break
			fi
			[ "$attempt" = 3 ] || sleep 1
		done
		[ "$found" = 1 ] || return 1
	done
	return 0
}

save_state()
{
	local file name service link dir old
	dir=$BACKUP.new.$$
	old=$BACKUP.old.$$
	rm -rf "$dir" "$old" || return 1
	mkdir -p "$dir" || return 1
	for file in /etc/config/dhcp /etc/config/stubby /etc/config/https-dns-proxy /etc/zapret2-luci/encrypted-dns.active; do
		name=${file##*/}
		if [ -f "$file" ]; then cp -p "$file" "$dir/$name" || return 1
		else : > "$dir/$name.absent" || return 1; fi
	done
	for service in https-dns-proxy stubby; do
		if command -v pidof >/dev/null 2>&1 && pidof "$service" >/dev/null 2>&1; then
			echo yes > "$dir/running.$service"
		else
			: > "$dir/running.$service"
		fi
		for link in /etc/rc.d/S*"$service"; do
			if [ -L "$link" ]; then
				echo yes > "$dir/enabled.$service"
				break
			fi
		done
		[ -f "$dir/enabled.$service" ] || : > "$dir/enabled.$service"
	done
	if [ -e "$BACKUP" ] && ! mv "$BACKUP" "$old"; then
		rm -rf "$dir"
		return 1
	fi
	if ! mv "$dir" "$BACKUP"; then
		[ -e "$old" ] && mv "$old" "$BACKUP"
		rm -rf "$dir"
		return 1
	fi
	rm -rf "$old"
}

restore_state()
{
	local file name service
	for file in /etc/config/dhcp /etc/config/stubby /etc/config/https-dns-proxy /etc/zapret2-luci/encrypted-dns.active; do
		name=${file##*/}
		if [ -f "$BACKUP/$name.absent" ]; then rm -f "$file"
		elif [ -f "$BACKUP/$name" ]; then cp -p "$BACKUP/$name" "$file"
		fi
	done
	for service in https-dns-proxy stubby; do
		[ -x "/etc/init.d/$service" ] || continue
		if grep -q '^yes$' "$BACKUP/enabled.$service" 2>/dev/null; then
			"/etc/init.d/$service" enable >/dev/null 2>&1
		else
			"/etc/init.d/$service" disable >/dev/null 2>&1
		fi
		if grep -q '^yes$' "$BACKUP/running.$service" 2>/dev/null; then
			"/etc/init.d/$service" restart >/dev/null 2>&1
		else
			"/etc/init.d/$service" stop >/dev/null 2>&1
		fi
	done
	[ -x /etc/init.d/dnsmasq ] && /etc/init.d/dnsmasq restart >/dev/null 2>&1
}

start_job()
{
	local action value command
	action=$1; value=$2
	mkdir -p /tmp/zapret2.d || fail "cannot create the job directory"
	rm -f "$LOG.rc"
	: > "$LOG"
	command="DNS_JOB=1 '$EXE_DIR/encrypted-dns.sh' _run '$action' '$value' >> '$LOG' 2>&1; rc=\$?; echo \$rc > '$LOG.rc'; rm -f '$PID'"
	start-stop-daemon -S -b -m -p "$PID" -x /bin/sh -- -c "$command" || fail "cannot start the DNS setup"
}

setup()
{
	local wanted proto name host ip path service doh_state=untested dot_state=untested
	wanted=$1
	case "$wanted" in auto|doh|dot) ;; *) fail "usage: encrypted-dns.sh setup auto|doh|dot" ;; esac
	[ -r "$SERVER_LIST" ] || fail "the packaged DNS server list is missing"
	save_state || fail "could not save the existing DNS configuration"
	while IFS='|' read -r proto name host ip path; do
		case "$proto:$wanted" in
			doh:dot|dot:doh) continue ;;
			doh:auto|dot:auto|doh:doh|dot:dot) ;;
			*) continue ;;
		esac
		printf 'probe|%s|%s|%s\n' "$proto" "$name" "$host" >&2
		case "$proto" in
			doh)
				[ "$doh_state" = failed ] && continue
				probe_doh "$host" "$ip" "$path" || { say "$name did not answer a DoH DNS query."; continue; }
				if [ "$doh_state" = untested ]; then
					if install_packages https-dns-proxy; then
						doh_state=ready
					else
						doh_state=failed
						say "Could not install the DoH service; testing DoT servers."
						restore_state
						continue
					fi
				fi
				if ! configure_doh "$name" "$host" "$ip" "$path"; then
					say "Configuration failed for $name. Testing the next server."
					restore_state
					continue
				fi
				;;
			dot)
				[ "$dot_state" = failed ] && continue
				probe_dot "$host" "$ip" || { say "$name did not complete a DoT TLS handshake."; continue; }
				if [ "$dot_state" = untested ]; then
					if install_packages stubby; then
						dot_state=ready
					else
						dot_state=failed
						say "Could not install the DoT service; testing the next server."
						restore_state
						continue
					fi
				fi
				if ! configure_dot "$host" "$ip"; then
					say "Configuration failed for $name. Testing the next server."
					restore_state
					continue
				fi
				;;
			*) continue ;;
		esac
		sleep 2
		if verify_dns; then
			service=https-dns-proxy
			[ "$proto" = dot ] && service=stubby
			if /etc/init.d/"$service" enable && mkdir -p /etc/zapret2-luci &&
				printf '%s|%s|%s\n' "$proto" "$name" "$host" > /etc/zapret2-luci/encrypted-dns.active; then
				rm -rf "$BACKUP"
				say "Configured $proto with $name ($host). The router now uses the selected encrypted DNS server."
				return 0
			fi
		fi
		say "$name did not pass the local DNS test. Restoring the previous settings and testing the next server."
		restore_state
	done < "$SERVER_LIST"
	restore_state
	rm -rf "$BACKUP"
	fail "no packaged DoH or DoT server passed the router's DNS test; previous DNS configuration restored"
}

case "${1:-}" in
	status)
		for pkg in https-dns-proxy stubby; do
			if installed "$pkg"; then say "$pkg|installed"; else say "$pkg|missing"; fi
		done
		busy && say "BUSY=1" || say "BUSY=0"
		[ -s /etc/zapret2-luci/encrypted-dns.active ] && say "ACTIVE=$(cat /etc/zapret2-luci/encrypted-dns.active)"
		[ -f "$LOG.rc" ] && say "RC=$(cat "$LOG.rc")"
		[ -f "$LOG" ] && say "LAST=$(tail -n 1 "$LOG")"
		;;
	install)
		case "${2:-}" in
			doh|dot) protocol=$2 ;;
			*) fail "usage: encrypted-dns.sh install doh|dot" ;;
		esac
		busy && { say "An encrypted DNS installation is already running."; exit 0; }
		start_job setup "$protocol"
		say "Testing the packaged DNS servers and configuring the first resolver that passes the router's local DNS check."
		;;
	setup)
		case "${2:-}" in auto|doh|dot) wanted=$2 ;; *) fail "usage: encrypted-dns.sh setup auto|doh|dot" ;; esac
		busy && { say "An encrypted DNS setup is already running."; exit 0; }
		start_job setup "$wanted"
		say "Testing the packaged DNS servers and configuring the first resolver that passes the router's local DNS check."
		;;
	_run)
		[ "${DNS_JOB:-}" = 1 ] || fail "internal command"
		[ "${2:-}" = setup ] || fail "invalid background operation"
		setup "${3:-auto}"
		;;
	*) fail "usage: encrypted-dns.sh status | setup auto|doh|dot" ;;
esac
