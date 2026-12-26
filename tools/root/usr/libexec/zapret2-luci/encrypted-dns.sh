#!/bin/sh

set -u

EXE_DIR=$(cd "$(dirname "$0")" 2>/dev/null || exit 1; pwd)
say() { printf '%s\n' "$*"; }
fail() { say "ERROR: $*"; exit 1; }
LOG=/tmp/zapret2.d/encrypted-dns.log
PID=/tmp/zapret2.d/encrypted-dns.pid
LOCK=/tmp/zapret2.d/encrypted-dns.lock
JOB=/tmp/zapret2.d/encrypted-dns.servers
SERVER_LIST=/usr/share/zapret2-luci/dns-resolvers.tsv
BACKUP=/tmp/zapret2.d/encrypted-dns-backup
DNS_TEST_DOMAINS="example.com youtube.com discord.com t.me"

. "$EXE_DIR/dns-monitor.sh"

busy()
{
	local pid
	[ ! -f "$LOG.rc" ] && [ -f "$PID" ] || return 1
	read -r pid < "$PID" || return 1
	case "$pid" in ''|*[!0-9]*) return 1 ;; esac
	[ -r "/proc/$pid/cmdline" ] && tr '\000' '\n' < "/proc/$pid/cmdline" | grep -Fxq "$EXE_DIR/encrypted-dns.sh"
}
is_gl() { [ -f /etc/glversion ] || [ -f /etc/config/glconfig ] || [ -d /usr/share/glinet ] || ls /etc/init.d/gl_* >/dev/null 2>&1; }

ipv4()
{
	printf '%s\n' "$1" | awk -F. '
		NF != 4 {exit 1}
		{for (i = 1; i <= 4; i++) if ($i !~ /^[0-9]+$/ || length($i) > 3 || ($i ~ /^0./) || $i+0 > 255) exit 1}'
}

valid_host()
{
	case "$1" in *[!0-9.]*)
		printf '%s\n' "$1" | awk -F. 'length($0)>253 {exit 1}
			{for (i=1; i<=NF; i++) if (length($i)>63 || $i !~ /^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?$/) exit 1}'
		;; *) ipv4 "$1" ;; esac
}

# Emit one data row, never a shell command. The fourth column is the dial IP;
# the optional sixth column names a port-53 resolver for https-dns-proxy -b.
manual_row()
{
	local proto name endpoint ip rest authority host port path
	proto=$1; name=$2; endpoint=$3; ip=${4:-}
	[ -n "$name" ] && [ "${#name}" -le 64 ] || fail "enter a server name (up to 64 characters)"
	case "$name" in *'|'*|*[[:cntrl:]]*) fail "invalid server name" ;; esac
	[ -n "$endpoint" ] && [ "${#endpoint}" -le 2048 ] || fail "enter a server address"
	case "$endpoint" in *[![:graph:]]*|*'|'*|*'#'*|*'\'*|*'{'*|*'}'*|*'['*|*']'*) fail "invalid server address" ;; esac
	case "$ip" in *[!0-9a-fA-F.:]*) fail "invalid IP address" ;; esac
	[ -z "$ip" ] || valid_ip "$ip" || fail "invalid IP address"
	case "$proto" in
		doh)
			case "$endpoint" in https://*) rest=${endpoint#https://} ;; *) fail "enter an https:// DNS URL" ;; esac
			authority=${rest%%[/?]*}
			path=${rest#"$authority"}
			case "$path" in /*) ;; *) path=/$path ;; esac
			printf '%s\n' "$path" | awk '{gsub(/%[0-9a-fA-F][0-9a-fA-F]/,""); if (index($0,"%") || $0 ~ /["<>^`]/) exit 1}' ||
				fail "invalid URL path or percent encoding"
			;;
		dot)
			[ -n "$ip" ] || fail "enter the IP address of the TLS server"
			authority=${endpoint#tls://}
			path=
			;;
		*) fail "choose doh or dot" ;;
	esac
	host=${authority%%:*}
	valid_host "$host" || fail "invalid server hostname"
	case "$authority" in
		*:*) port=${authority#*:}
			case "$port" in ''|0*|*[!0-9]*) fail "invalid server port" ;; esac
			[ "${#port}" -le 5 ] && [ "$port" -le 65535 ] || fail "invalid server port"
			;;
	esac
	if [ "$proto" = doh ]; then
		printf 'doh|%s|%s||%s|%s\n' "$name" "$authority" "$path" "$ip"
	else
		printf 'dot|%s|%s|%s|\n' "$name" "$authority" "$ip"
	fi
}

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
		say "No supported OpenWrt package manager found."
		return 1
	fi
}

probe_doh()
{
	local authority host port ip url bootstrap query answer metadata
	authority=$1; ip=$2; url=$3; bootstrap=${4:-}
	host=${authority%%:*}; port=${authority#*:}; [ "$port" != "$authority" ] || port=443
	if [ -z "$ip" ] && [ -n "$bootstrap" ]; then
		if ipv4 "$host"; then ip=$host
		else
			ip=$(nslookup -type=A -timeout=3 "$host" "$bootstrap" 2>/dev/null | awk '
				/^Name:/ {answer=1}
				answer && /^Address/ {v=$NF; if (v ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/) {print v; exit}}')
			valid_ip "$ip" || return 1
		fi
	fi
	set --
	case "$ip" in *:*) ip="[$ip]" ;; esac
	[ -z "$ip" ] || set -- --resolve "$host:$port:$ip"
	query=$(mktemp "$TMP.query.XXXXXX") || return 1
	answer=$query.answer
	mkdir -p /tmp/zapret2.d || return 1
	dns_query > "$query" || return 1
	metadata=$(curl -q -gfsS --max-filesize 65535 --max-time 7 "$@" \
		-H 'accept: application/dns-message' -H 'content-type: application/dns-message' \
		--data-binary "@$query" "https://$authority$url" -o "$answer" \
		-w '%{http_code}|%{content_type}' 2>/dev/null) || {
		rm -f "$query" "$answer"
		return 1
	}
	local rc=1
	case "$metadata" in '200|application/dns-message'|'200|application/dns-message;'*)
		valid_answer "$answer" && rc=0 ;;
	esac
	rm -f "$query" "$answer"
	return "$rc"
}

configure_doh()
{
	local name host ip path section bootstrap_dns alternate
	name=$1; host=$2; ip=$3; path=$4
	[ -f /etc/config/https-dns-proxy ] || : > /etc/config/https-dns-proxy || return 1
	uci -q get https-dns-proxy.config >/dev/null 2>&1 || uci set https-dns-proxy.config=main || return 1
	uci set https-dns-proxy.config.force_dns='0' || return 1
	uci set https-dns-proxy.config.dnsmasq_config_update='-' || return 1
	while uci -q get 'https-dns-proxy.@https-dns-proxy[0]' >/dev/null 2>&1; do
		uci delete 'https-dns-proxy.@https-dns-proxy[0]' || return 1
	done
	section=$(uci add https-dns-proxy https-dns-proxy) || return 1
	if [ -n "$ip" ]; then
		# https-dns-proxy/c-ares exits during startup with only one bootstrap
		# resolver. Keep the selected address first and add a distinct fallback.
		case "$ip" in
			1.1.1.1) alternate=1.0.0.1 ;;
			1.0.0.1) alternate=1.1.1.1 ;;
			8.8.8.8) alternate=8.8.4.4 ;;
			8.8.4.4) alternate=8.8.8.8 ;;
			*) alternate=1.1.1.1 ;;
		esac
		bootstrap_dns=$ip,$alternate
		uci set "https-dns-proxy.$section.bootstrap_dns=$bootstrap_dns" || return 1
	fi
	uci set "https-dns-proxy.$section.resolver_url=https://$host$path" || return 1
	uci set "https-dns-proxy.$section.listen_port=5053" || return 1
	uci commit https-dns-proxy || return 1
	/etc/init.d/https-dns-proxy restart && route_dns 5053
}

configure_dot()
{
	local host ip port
	host=${1%%:*}; port=${1#*:}; ip=$2
	[ -f /etc/config/stubby ] || : > /etc/config/stubby || return 1
	uci -q get stubby.global >/dev/null 2>&1 || uci set stubby.global=stubby || return 1
	uci set stubby.global.manual='0' || return 1
	uci -q delete stubby.global.dns_transport || :
	uci add_list stubby.global.dns_transport='GETDNS_TRANSPORT_TLS' || return 1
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
	[ "$port" = "$1" ] || uci set "stubby.$section.tls_port=$port" || return 1
	uci commit stubby || return 1
	# On 24.10 the init script inherits our private umask and creates a
	# root-only directory. The unprivileged daemon must traverse it.
	if id stubby >/dev/null 2>&1; then
		[ ! -L /var/etc/stubby ] && mkdir -p /var/etc/stubby || return 1
		if ls -nd /var/etc/stubby | grep -qE '^drwx------ +[0-9]+ +0 '; then
			chgrp stubby /var/etc/stubby && chmod 0710 /var/etc/stubby || return 1
		fi
	fi
	/etc/init.d/stubby restart || return 1
	route_dns 5453
}

verify_dns()
{
	local domain attempt answer found
	for domain in $DNS_TEST_DOMAINS; do
		found=
		for attempt in 1 2 3; do
			if [ -n "${1:-}" ]; then
				answer=$(nslookup "-port=$1" -timeout=3 "$domain" 127.0.0.1 2>/dev/null)
			else
				answer=$(nslookup "$domain" 127.0.0.1 2>/dev/null)
			fi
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
	for file in /etc/config/firewall /etc/config/dhcp /etc/config/stubby /etc/config/https-dns-proxy /etc/zapret2-luci/encrypted-dns.active; do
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

restore_configs()
{
	local file name
	for file in /etc/config/firewall /etc/config/dhcp /etc/config/stubby /etc/config/https-dns-proxy /etc/zapret2-luci/encrypted-dns.active; do
		name=${file##*/}
		if [ -f "$BACKUP/$name.absent" ]; then rm -f "$file" || return 1
		else cp -p "$BACKUP/$name" "$file" || return 1
		fi
	done
}

restore_state()
{
	local service pkg
	for pkg in dhcp stubby https-dns-proxy firewall; do uci -q revert "$pkg" || :; done
	# https-dns-proxy edits dhcp on stop. Stop it before restoring any files.
	for service in https-dns-proxy stubby; do
		[ ! -x "/etc/init.d/$service" ] || "/etc/init.d/$service" stop >/dev/null 2>&1 || :
	done
	restore_configs || return 1
	for service in https-dns-proxy stubby; do
		[ -x "/etc/init.d/$service" ] || continue
		if grep -q '^yes$' "$BACKUP/enabled.$service" 2>/dev/null; then
			"/etc/init.d/$service" enable >/dev/null 2>&1 || return 1
		else
			"/etc/init.d/$service" disable >/dev/null 2>&1 || return 1
		fi
		if grep -q '^yes$' "$BACKUP/running.$service" 2>/dev/null; then
			"/etc/init.d/$service" start >/dev/null 2>&1 || return 1
		fi
	done
	# Its start may also rewrite dhcp. Restore the exact snapshot before reloading dnsmasq.
	restore_configs || return 1
	if [ -x /etc/init.d/firewall ]; then /etc/init.d/firewall reload >/dev/null 2>&1 || return 1; fi
	[ -x /etc/init.d/dnsmasq ] && /etc/init.d/dnsmasq restart >/dev/null 2>&1
}

rollback_setup()
{
	# Merge DNS into the latest DHCP state if another client committed unrelated edits.
	if [ -s "$BACKUP/dhcp" ] && [ -f /etc/config/dhcp ] && command -v uci >/dev/null &&
		uci -q get "$DNSMASQ" >/dev/null && grep -q 'config.*dnsmasq' "$BACKUP/dhcp"; then
		rm -rf "$TMP.uci"
		mkdir -p "$TMP.uci/deltas" || return 1
		[ ! -f "$TMP.exceptions" ] || cp "$TMP.exceptions" "$BACKUP/exceptions"
		original_dhcp "$BACKUP" "$BACKUP" || return 1
		rm -rf "$TMP.uci"
	fi
	restore_state
}

start_job()
{
	local rows
	rows=$1
	is_gl && fail "use the GL.iNet encrypted DNS settings"
	mkdir -p /tmp/zapret2.d || fail "cannot create the job directory"
	umask 077
	exec 9>"$LOCK" || fail "cannot open the setup lock"
	flock -n 9 && ! busy || fail "an encrypted DNS setup is already running"
	printf '%s\n' "$rows" > "$JOB" || fail "cannot write the DNS server selection"
	printf '%s\n%s\n' "$MODE" "$OPTIONS" > "$TMP.request" || fail "cannot write job settings"
	rm -f "$LOG.rc" "$PID"
	: > "$LOG" || fail "cannot open the DNS setup log"
	# start-stop-daemon writes the worker PID and detaches it from rpcd.
	DNS_JOB=1 start-stop-daemon -S -b -m -p "$PID" -x /bin/sh -- "$EXE_DIR/encrypted-dns.sh" _run 9>&- ||
		fail "cannot start the DNS setup"
	# BusyBox's launcher can return before its detached child has written the PID.
	# The worker keeps its PID until it obtains this lock for cleanup below.
	local attempt
	for attempt in 1 2 3 4 5; do busy && break; sleep 1; done
	busy || fail "the DNS setup worker did not start"
	exec 9>&-
}

setup()
{
	local proto name host ip path bootstrap service other port pkg dirty=0 selected
	local doh_state=untested dot_state=untested
	is_gl && fail "use the GL.iNet encrypted DNS settings"
	clean_uci
	if [ -d "$BACKUP" ]; then
		restore_state || fail "could not restore interrupted DNS setup; backup at $BACKUP"
	fi
	if [ "$MODE" = auto ]; then benchmark || fail "no stable DNS servers"; fi
	clean_uci
	save_state || fail "could not save the existing DNS configuration"
	remember || fail "cannot save original DNS settings"
	while IFS='|' read -r proto name host ip path bootstrap; do
		selected="$proto|$name|$host|$ip|$path|$bootstrap"
		printf 'probe|%s|%s|%s\n' "$proto" "$name" "$host" >&2
		case "$proto" in
			doh)
				[ "$doh_state" = failed ] && continue
				bootstrap=${bootstrap:-$ip}
				probe_doh "$host" "$ip" "$path" "$bootstrap" || { say "$name did not answer a DoH DNS query."; continue; }
				service=https-dns-proxy; other=stubby; port=5053
				;;
			dot)
				[ "$dot_state" = failed ] && continue
				service=stubby; other=https-dns-proxy; port=5453
				;;
			plain) service=plain; port= ;;
			*) continue ;;
		esac
		dirty=1
		if [ "$service" != plain ] && ! installed "$service" && ! install_packages "$service"; then
			if [ "$proto" = doh ]; then doh_state=failed; else dot_state=failed; fi
			say "Could not install $service."
		elif activate_resolver && { [ -z "$port" ] || verify_dns "$port"; } && verify_dns &&
			redirect "$force" && schedule 1 &&
			printf '%s|%s|%s\n' "$proto" "$name" "$host" > "$ACTIVE.new" &&
			mv "$ACTIVE.new" "$ACTIVE" && plan; then
			cp "$TMP.exceptions" "$BASE.original/exceptions"
			record "$MODE" "$proto|$name|$host"
			echo "$(date +%s) 0 $(date +%s)" > "$TMP.health"
			rm -f "$TMP.live"
			rm -rf "$BACKUP"
			check_route || :
			say "Configured $proto with $name ($host)."
			return 0
		else
			say "$name did not pass setup and local DNS checks."
		fi
		rollback_setup || fail "could not fully restore DNS settings; backup at $BACKUP"
	done < "$JOB"
	rm -rf "$BACKUP"
	[ "$dirty" = 1 ] && fail "no selected server passed the router DNS check; previous settings restored"
	fail "no selected encrypted DNS server answered its probe"
}

activate_resolver()
{
	if [ "$proto" = plain ]; then
		local item
		for item in stubby https-dns-proxy; do
			[ ! -x "/etc/init.d/$item" ] || { "/etc/init.d/$item" stop && "/etc/init.d/$item" disable; } || return 1
		done
		route_dns plain
		return
	fi
	# The other managed service must not reclaim dnsmasq on its next restart.
	if [ -x "/etc/init.d/$other" ] && { [ "$other" = https-dns-proxy ] ||
		grep -q '^dot|' "$BACKUP/encrypted-dns.active" 2>/dev/null; }; then
		"/etc/init.d/$other" stop || ! pidof "$other" >/dev/null 2>&1 || return 1
		"/etc/init.d/$other" disable || return 1
	fi
	"/etc/init.d/$service" enable || return 1
	if [ "$proto" = doh ]; then configure_doh "$name" "$host" "$bootstrap" "$path"
	else configure_dot "$host" "$ip"; fi
}

finish_job()
{
	local rc=$?
	exec 9>"$LOCK" || return 1
	flock 9 || return 1
	rm -f "$JOB" "$TMP.request"
	printf '%s\n' "$rc" > "$LOG.rc"
	rm -f "$PID"
}

case "${1:-}" in
	measure|check|disable)
		MODE=$1
		case "$MODE" in
			measure)
				case "${2:-auto}" in auto|doh|dot) ;; *) fail "invalid filter" ;; esac
				rows=$(awk -F'|' -v p="${2:-auto}" 'p=="auto" || $1==p' "$SERVER_LIST")
				start_job "$rows" ;;
			*) start_job - ;;
		esac
		;;
	tick)
		[ -s "$BASE.plan" ] || exit 0
		is_gl && exit 0
		umask 077
		mkdir -p /tmp/zapret2.d || exit 1
		exec 9>"$LOCK" || exit 1
		flock -n 9 && ! busy || exit 0
		MODE=tick
		tick
		;;
	results) [ ! -f "$RESULTS" ] || cat "$RESULTS" ;;
	history) [ ! -f "$HISTORY" ] || cat "$HISTORY" ;;
	list)
		cut -d '|' -f 1-5 "$SERVER_LIST"
		;;
	status)
		is_gl && say "GL=1" || say "GL=0"
		for pkg in https-dns-proxy stubby; do
			if installed "$pkg"; then say "$pkg|installed"; else say "$pkg|missing"; fi
		done
		if busy || { [ -d /tmp/zapret2.d ] && ! (exec 9>"$LOCK"; flock -n 9) 2>/dev/null; }; then
			say "BUSY=1"
		else
			say "BUSY=0"
		fi
		[ ! -s "$TMP.request" ] || say "ACTION=$(head -n 1 "$TMP.request")"
		say "CONFLICTS=$(conflicts | tr '\n' ' ')"
		[ ! -d "$BASE.original" ] || say "RESTORE=1"
		[ ! -s "$TMP.live" ] || say "LIVE=$(cat "$TMP.live")"
		if [ -s "$BASE.plan" ]; then
			say "OPTIONS=$(head -n 1 "$BASE.plan")"
			say "PLAN=$(tail -n +2 "$BASE.plan" | cut -d'|' -f1,2 | tr '\n' ';')"
		fi
		[ -s /etc/zapret2-luci/encrypted-dns.active ] && say "ACTIVE=$(cat /etc/zapret2-luci/encrypted-dns.active)"
		if [ ! -f "$HISTORY" ] || [ ! "$HISTORY" -nt "$LOG.rc" ] || busy; then
			[ -f "$LOG.rc" ] && say "RC=$(cat "$LOG.rc")"
			[ -f "$LOG" ] && say "LAST=$(tail -n 1 "$LOG")"
		fi
		:
		;;
	install|setup|manage)
		if [ "$1" = manage ]; then
			[ "$#" -ge 10 ] || fail "missing DNS settings"
			shift
			for arg in "$1" "$2" "$3" "$4" "$5" "$6" "$7" "$8"; do
				case "$arg" in *'|'*|*[[:cntrl:]]*) fail "invalid DNS setting" ;; esac
			done
			OPTIONS="$1|$2|$3|$4|$5|$6|$7|$8"
			settings
			shift 8
			set -- setup "$@"
		fi
		case "$1:${2:-}" in
			setup:auto|setup:doh|setup:dot|install:doh|install:dot)
				[ "$#" = 2 ] || fail "unexpected setup arguments"
				MODE=auto
				rows=$(awk -F'|' -v p="$2" 'p=="auto" || $1==p' "$SERVER_LIST") || exit 1
				;;
			setup:preset)
				[ "$#" = 4 ] || fail "usage: setup preset doh|dot name"
				case "$3" in doh|dot) ;; *) fail "choose doh or dot" ;; esac
				rows=$(awk -F'|' -v p="$3" -v n="$4" '$1==p && $2==n' "$SERVER_LIST") || exit 1
				;;
			setup:manual)
				[ "$#" = 5 ] || [ "$#" = 6 ] || fail "usage: setup manual doh|dot name endpoint [IPv4]"
				rows=$(manual_row "$3" "$4" "$5" "${6:-}") || { say "$rows"; exit 1; }
				;;
			*) fail "choose auto, doh, dot, preset or manual" ;;
		esac
		[ -n "$rows" ] || fail "no matching DNS server"
		start_job "$rows"
		say "Checking the selected DNS servers."
		;;
	_run)
		[ "${DNS_JOB:-}" = 1 ] || fail "internal command"
		exec >> "$LOG" 2>&1
		trap finish_job EXIT
		MODE=$(head -n 1 "$TMP.request")
		OPTIONS=$(sed -n '2p' "$TMP.request")
		settings
		case "$MODE" in
			measure) benchmark || fail "no stable DNS servers"; say "DNS measurement complete" ;;
			check) check_route || fail "DNS verification failed"; say "DNS verified" ;;
			disable) disable_dns ;;
			setup|auto) setup ;;
			*) fail "unknown DNS operation" ;;
		esac
		;;
	*) fail "usage: encrypted-dns.sh list | status | setup auto|doh|dot|preset|manual" ;;
esac
