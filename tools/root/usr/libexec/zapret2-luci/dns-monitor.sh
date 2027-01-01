# Sourced by encrypted-dns.sh and the GL.iNet diagnostic subshell. All files containing URLs are private.
BASE=/etc/zapret2-luci/encrypted-dns
ACTIVE=/etc/zapret2-luci/encrypted-dns.active
TMP=/tmp/zapret2.d/encrypted-dns
RESULTS=$TMP.results
HISTORY=$TMP.history
CRON=/etc/crontabs/root
DNSMASQ='dhcp.@dnsmasq[0]'
DEFAULTS='5|3|15|0|0|||'
OPTIONS=$DEFAULTS
MODE=setup

valid_ip()
{
	case "$1" in
		*:*) printf '%s\n' "$1" | awk -F: '
			/[^0-9a-fA-F:]|:::|^:[^:]|[^:]:$/ {exit 1}
			{n=0; for(i=1;i<=NF;i++){if(length($i)>4)exit 1; if(length($i))n++}
			 c=gsub(/::/,""); exit !(c==1 ? n<8 : c==0 && n==8)}' ;;
		*) ipv4 "$1" ;;
	esac
}

settings()
{
	local key domain
	IFS='|' read -r interval threshold delay plain force exceptions second third <<EOF
$OPTIONS
EOF
	for key in "$interval" "$threshold" "$delay"; do
		case "$key" in ''|0*|*[!0-9]*|?????*) fail "invalid DNS monitoring interval" ;; esac
	done
	[ "$interval" -le 1440 ] && [ "$threshold" -le 20 ] && [ "$delay" -le 1440 ] ||
		fail "DNS monitoring values out of range"
	case "$plain$force" in 00|01|10|11) ;; *) fail "invalid DNS switch" ;; esac
	case "$exceptions" in *[!A-Za-z0-9.,@:-]*) fail "invalid DNS exception" ;; esac
	[ "${#exceptions}" -le 512 ] || fail "too many DNS exceptions"
	for domain in $(echo "$exceptions" | tr ',' ' '); do
		case "$domain" in *@*) valid_host "${domain%@*}" && valid_ip "${domain#*@}" || fail "invalid DNS exception" ;; *) fail "use domain@IP" ;; esac
	done
	for key in "$second" "$third"; do
		[ -z "$key" ] || preset "$key" >/dev/null || fail "unknown backup server"
	done
}

preset()
{
	awk -F'|' -v k="$1" '$1":"$2==k {print; found=1} END {exit !found}' "$SERVER_LIST"
}

conflicts()
{
	local s
	for s in AdGuardHome adguardhome smartdns mosdns podkop dnscrypt-proxy dnscrypt-proxy2 stubby https-dns-proxy; do
		case "$s" in stubby|https-dns-proxy)
			[ ! -s "$ACTIVE" ] || continue ;;
		esac
		if pidof "$s" >/dev/null 2>&1 || { [ -x "/etc/init.d/$s" ] && "/etc/init.d/$s" enabled >/dev/null 2>&1; }; then
			echo "$s"
		fi
	done
}

clock_ms() { awk '{printf "%.0f\n",$1*1000}' /proc/uptime; }

# One TLS client on pipes. No listening port or changes to Stubby/dnsmasq.
probe_dot()
(
	host=${1%%:*}; port=${1#*:}; [ "$port" != "$1" ] || port=853
	case "$2" in *:*) addr="[$2]" ;; *) addr=$2 ;; esac
	dir=$(mktemp -d "$TMP.tls.XXXXXX") || exit 1
	trap 'rm -rf "$dir"' EXIT
	cat > "$dir/config" <<EOF
client = yes
connect = $addr:$port
sni = $host
checkHost = $host
verifyChain = yes
CAfile = /etc/ssl/certs/ca-certificates.crt
TIMEOUTconnect = 3
TIMEOUTidle = 3
TIMEOUTclose = 0
EOF
	mkfifo "$dir/in" "$dir/out" || exit 1
	exec 7<>"$dir/in"
	stunnel "$dir/config" 7>&- < "$dir/in" > "$dir/out" 2>/dev/null &
	pid=$!
	(sleep "${DNS_QUERY_TIMEOUT:-6}"; kill "$pid" 2>/dev/null) 7>&- &
	timer=$!
	exec 8<"$dir/out"
	# One length-prefixed DNS message. Keep the writer open until the reply arrives.
	if [ -n "${DNS_PACKET:-}" ]; then
		printf "\\$(printf '%03o' "$((DNS_LENGTH/256))")\\$(printf '%03o' "$((DNS_LENGTH%256))")" >&7
	else
		printf '\000\035' >&7
	fi
	dns_query >&7
	size=$(dd bs=1 count=2 <&8 2>/dev/null | hexdump -v -e '1/1 "%02x"')
	if [ "${#size}" = 4 ] && [ "$((0x$size))" -ge 33 ]; then
		dd bs=1 count="$((0x$size))" <&8 > "$dir/answer" 2>/dev/null
	fi
	exec 7>&- 8<&-
	kill "$timer" "$pid" 2>/dev/null || :
	wait "$pid" 2>/dev/null || :
	[ -s "$dir/answer" ] && [ "$(wc -c < "$dir/answer")" -eq "$((0x$size))" ] && valid_answer "$dir/answer"
)

dns_query()
{
	if [ -n "${DNS_PACKET:-}" ]; then cat "$DNS_PACKET"; return; fi
	printf '\000\001\001\000\000\001\000\000\000\000\000\000\007example\003com\000\000\001\000\001'
}

valid_answer()
{
	# Match transaction, QR/opcode/TC/rcode, question, then validate A/IN RDATA.
	hexdump -v -e '1/1 "%02x"' "$1" | awk -v question="${DNS_QUESTION:-076578616d706c6503636f6d0000010001}" -v public_only="${DNS_PACKET:+1}" '
	function num(s, i,x) {for(i=1;i<=length(s);i++) x=x*16+index("0123456789abcdef",substr(s,i,1))-1;return x}
	/^00018[01][0-9a-f]00001/ && substr($0,25,length(question))==question {
		p=25+length(question); n=num(substr($0,13,4))
		while(n-- && p<=length($0)){
			while(p<=length($0)){
				k=num(substr($0,p,2));p+=2
				if(k>=192){p+=2;break}
				if(!k)break
				if(k>63){invalid=1;exit}
				p+=k*2
			}
			len=num(substr($0,p+16,4)); if(p+19+2*len>length($0)){invalid=1;exit}
			if(substr($0,p,8)=="00010001" && len==4){
				a=num(substr($0,p+20,2)); b=num(substr($0,p+22,2))
				if(substr($0,p+20,8)=="00000000")invalid=1
				if(public_only && (a==0 || a==10 || a==127 || a>=224 || (a==169 && b==254) ||
					(a==172 && b>=16 && b<=31) || (a==192 && b==168) ||
					(a==198 && (b==18 || b==19)) || (a==100 && b>=64 && b<=127)))invalid=1
				ok=1
			}
			p+=20+2*len
		}
	} END {exit !ok || invalid || n>=0}'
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
	dns_query > "$query" || { rm -f "$query"; return 1; }
	metadata=$(curl -q -gfsS --max-filesize 65535 --max-time "${DNS_QUERY_TIMEOUT:-7}" "$@" \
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

sample()
{
	local proto name host ip path bootstrap attempt start sum=0 good=0
	IFS='|' read -r proto name host ip path bootstrap <<EOF
$1
EOF
	for attempt in 1 2 3; do
		start=$(clock_ms)
		case "$proto" in
			doh) probe_doh "$host" "$ip" "$path" "$bootstrap" || continue ;;
			dot) probe_dot "$host" "$ip" || continue ;;
			*) return 1 ;;
		esac
		sum=$((sum+$(clock_ms)-start))
		good=$((good+1))
	done
	[ "$good" = 0 ] || sum=$((sum/good))
	printf '%s|%s|%s|%s\n' "$good" "$sum" "$proto" "$name" >> "${SAMPLE_FILE:-$RESULTS}"
	printf '%s|%s|%s\n' "$(( (3-good)*100000+sum ))" "$good" "$1"
}

benchmark()
{
	local row n=0
	: > "$RESULTS"
	rm -rf "$TMP.batch"
	mkdir "$TMP.batch" || return 1
	while IFS= read -r row; do
		n=$((n+1))
		sample "$row" > "$TMP.batch/$n" &
		[ $((n%3)) != 0 ] || wait
	done < "$JOB"
	wait
	sort -n "$TMP.batch"/* | awk -F'|' '$2>=2' | cut -d'|' -f3- > "$JOB"
	rm -rf "$TMP.batch"
	[ -s "$JOB" ]
}

# Keep provider selection separate from ssid, lease and other DHCP settings.
route_dns()
{
	local server domain
	uci -q get "$DNSMASQ" >/dev/null || return 1
	for server in $(uci -q get "$DNSMASQ.server"); do
		case "$server" in
			'/#/'*) ;;
			/*) grep -Fxq "$server" "$BASE.original/exceptions" 2>/dev/null || continue ;;
		esac
		uci -q del_list "$DNSMASQ.server=$server" || return 1
	done
	for server in doh_server doh_backup_server doh_backup_noresolv; do
		uci -q delete "$DNSMASQ.$server" || :
	done
	: > "$TMP.exceptions"
	for domain in $(echo "$exceptions" | tr ',' ' '); do
		server="/${domain%@*}/${domain#*@}"
		uci add_list "$DNSMASQ.server=$server" || return 1
		echo "$server" >> "$TMP.exceptions"
	done
	if [ "$1" = plain ]; then
		uci set "$DNSMASQ.noresolv=0" || return 1
	else
		uci add_list "$DNSMASQ.server=127.0.0.1#$1" || return 1
		uci set "$DNSMASQ.noresolv=1" || return 1
	fi
	uci commit dhcp && /etc/init.d/dnsmasq restart
}

redirect()
{
	local rule=firewall.z2_dns
	if uci -q get "$rule" >/dev/null; then
		[ "$(uci -q get "$rule.name")" = 'Zapret2 DNS' ] || return 1
		uci delete "$rule" || return 1
	elif [ "$1" = 0 ]; then
		return 0
	fi
	if [ "$1" = 1 ]; then
		uci set "$rule=redirect" && uci set "$rule.name=Zapret2 DNS" &&
			uci set "$rule.src=lan" && uci set "$rule.src_dport=53" &&
			uci set "$rule.dest_port=53" && uci set "$rule.proto=tcp udp" &&
			uci set "$rule.family=any" && uci set "$rule.target=DNAT" || return 1
	fi
	uci commit firewall && /etc/init.d/firewall reload
}

schedule()
{
	local tag=zapret2-luci-encrypted-dns
	if [ "$1" = 1 ]; then
		mkdir -p /etc/crontabs && touch "$CRON" || return 1
		grep -Fq "$tag" "$CRON" && return 0
		printf '\n* * * * * %s/encrypted-dns.sh tick >/dev/null 2>&1 # %s\n' "$EXE_DIR" "$tag" >> "$CRON" || return 1
	else
		[ -f "$CRON" ] && grep -Fq "$tag" "$CRON" || return 0
		sed -i "/$tag/d" "$CRON" || return 1
	fi
	[ ! -x /etc/init.d/cron ] || /etc/init.d/cron restart
}

remember()
{
	[ -d "$BASE.original" ] && return 0
	mkdir -p /etc/zapret2-luci || return 1
	cp -R "$BACKUP" "$BASE.new.$$" && mv "$BASE.new.$$" "$BASE.original"
}

record()
{
	printf '%s|%s|%s\n' "$(date +%s)" "$1" "$2" >> "$HISTORY"
	tail -n 50 "$HISTORY" > "$HISTORY.new" && mv "$HISTORY.new" "$HISTORY"
}

check_route()
{
	local proto name host port start state=down servers
	[ -s "$ACTIVE" ] || return 1
	IFS='|' read -r proto name host < "$ACTIVE"
	case "$proto" in doh) port=5053 ;; dot) port=5453 ;; plain) port=plain ;; *) return 1 ;; esac
	start=$(clock_ms)
	servers=$(uci -q get "$DNSMASQ.server")
	if [ "$port" = plain ]; then
		verify_dns && state=plain
	elif verify_dns "$port"; then
		state=route
		if [ "$(uci -q get "$DNSMASQ.noresolv")" = 1 ] &&
			printf '%s\n' "$servers" | awk '{for(i=1;i<=NF;i++)if($i!~/^\// || $i~/^\/#\//)print $i}' |
			awk -v expected="127.0.0.1#$port" '$0==expected{ok++} END{exit !(NR==1 && ok==1)}' && verify_dns; then
			state=ok
		fi
	fi
	echo "$(date +%s)|$state|$(( $(clock_ms)-start ))|$proto|$name" > "$TMP.live.new"
	mv "$TMP.live.new" "$TMP.live"
	[ "$state" = ok ] || [ "$state" = plain ]
}

clean_uci()
{
	local pkg
	for pkg in dhcp stubby https-dns-proxy firewall; do
		[ -z "$(uci -q changes "$pkg")" ] || fail "apply or revert pending changes in $pkg before setting up encrypted DNS"
	done
}

# Restore only the DNS options of dnsmasq. Preserve leases and rules created later.
snapshot_uci()
{
	uci -q -c "$TMP.uci" -P "$TMP.uci/deltas" "$@"
}

original_dhcp()
{
	local option value server current original
	local saved=${1:-$BASE.original} output=${2:-$restore}
	local src='z2original.@dnsmasq[0]' dst='z2merged.@dnsmasq[0]'
	[ -s "$saved/dhcp" ] || return 1
	# Different package names keep /tmp/.uci/dhcp changes out of both snapshots.
	cp -p "$saved/dhcp" "$TMP.uci/z2original" &&
		cp -p /etc/config/dhcp "$TMP.uci/z2merged" || return 1
	snapshot_uci get "$src" >/dev/null && snapshot_uci get "$dst" >/dev/null || return 1
	current=$(snapshot_uci get "$dst.server" || :)
	original=$(snapshot_uci get "$src.server" || :)
	for option in noresolv doh_backup_noresolv doh_server doh_backup_server server; do
		snapshot_uci delete "$dst.$option" || :
		value=$(snapshot_uci get "$src.$option") || continue
		case "$option" in
			*noresolv) snapshot_uci set "$dst.$option=$value" || return 1 ;;
			*) if [ -z "$value" ]; then
				snapshot_uci add_list "$dst.$option=" || return 1
			else
				for server in $value; do
					snapshot_uci add_list "$dst.$option=$server" || return 1
				done
			fi ;;
		esac
	done
	for server in $current; do
		case "$server" in '/#/'*) continue ;; /*) ;; *) continue ;; esac
		case " $original " in *" $server "*) continue ;; esac
		grep -Fxq "$server" "$saved/exceptions" 2>/dev/null && continue
		snapshot_uci add_list "$dst.server=$server" || return 1
	done
	# -P isolates deltas but suppresses commit on OpenWrt. Export the merged view.
	snapshot_uci -N export z2merged > "$TMP.uci/export" &&
		sed '1d' "$TMP.uci/export" > "$output/dhcp" &&
		uci -q -c "$output" get "$DNSMASQ" >/dev/null
}

disable_dns()
{
	[ -d "$BASE.original" ] || fail "no saved DNS settings"
	clean_uci
	save_state || fail "cannot save DNS state"
	rm -rf "$TMP.uci"
	mkdir -p "$TMP.uci/deltas" || fail "cannot prepare DNS restore"
	local restore=$TMP.restore
	rm -rf "$restore"
	cp -R "$BASE.original" "$restore" || fail "cannot read original configuration"
	# Restore only our firewall rule, not a historical copy of the whole firewall.
	if [ -f /etc/config/firewall ]; then cp -p /etc/config/firewall "$restore/firewall" || fail "cannot save firewall"; fi
	if original_dhcp &&
		( BACKUP=$restore; restore_state ) && cmp -s /etc/config/dhcp "$restore/dhcp" && redirect 0 && schedule 0; then
		rm -rf "$BASE.original" "$BACKUP" "$restore" "$TMP.uci"
		rm -f "$BASE.plan" "$TMP.live" "$TMP.health"
		record restored -
		say "Original DNS settings restored."
		return
	fi
	restore_state || fail "restore incomplete, backup retained"
	fail "could not disable encrypted DNS"
}

plan()
{
	local key
	if [ "$MODE" = tick ]; then return 0; fi
	{
		echo "$OPTIONS"
		if [ -n "$second$third" ]; then
			echo "$selected"
			for key in "$second" "$third"; do
				[ -z "$key" ] || preset "$key"
			done
		else
			echo "$selected"
			awk -F'|' -v s="$(echo "$selected" | cut -d'|' -f1-3)" '$1"|"$2"|"$3==s{found=1;next} found && ++n<=2' "$JOB"
		fi
	} | awk '!seen[$0]++' > "$BASE.plan.new" &&
		mv "$BASE.plan.new" "$BASE.plan"
}

tick()
{
	local now last=0 failures=0 switched=0 current primary
	[ -s "$BASE.plan" ] && [ -s "$ACTIVE" ] || return 0
	# The WAN hotplug trigger starts https-dns-proxy after procd. A delayed
	# first start must not count towards the plaintext fallback threshold.
	if [ ! -s "$TMP.health" ] && awk '$1 < 90 {early=1} END {exit !early}' /proc/uptime; then
		return 0
	fi
	OPTIONS=$(head -n 1 "$BASE.plan")
	settings
	now=$(date +%s)
	[ ! -s "$TMP.health" ] || read -r last failures switched < "$TMP.health"
	[ "$now" -lt "$last" ] || [ $((now-last)) -ge $((interval*60)) ] || return 0
	current=$(cut -d'|' -f1-3 "$ACTIVE")
	primary=$(sed -n '2p' "$BASE.plan")
	if check_route; then
		echo "$now 0 $switched" > "$TMP.health"
		[ "$current" != "$(echo "$primary" | cut -d'|' -f1-3)" ] || return 0
		[ "$now" -lt "$switched" ] || [ $((now-switched)) -ge $((delay*60)) ] || return 0
		# Do not disturb a healthy backup until the primary passes all probes.
		if [ "$current" = 'plain|ISP|WAN' ]; then
			tail -n +2 "$BASE.plan" > "$JOB"
			benchmark || return 0
		else
			[ "$(SAMPLE_FILE=/dev/null sample "$primary" | cut -d'|' -f2)" = 3 ] || return 0
			echo "$primary" > "$JOB"
		fi
	else
		failures=$((failures+1))
		echo "$now $failures $switched" > "$TMP.health"
		[ "$failures" -ge "$threshold" ] || return 0
		record failed "$current"
		tail -n +2 "$BASE.plan" | awk -F'|' -v c="$current" '$1"|"$2"|"$3!=c' > "$JOB"
		if [ "$plain" = 1 ] && [ "$current" != 'plain|ISP|WAN' ]; then echo 'plain|ISP|WAN||' >> "$JOB"; fi
		# A single configured resolver still needs a restart after a service crash.
		[ -s "$JOB" ] || echo "$primary" > "$JOB"
	fi
	setup
}
