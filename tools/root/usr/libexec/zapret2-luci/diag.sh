#!/bin/sh

EXE_DIR=$(cd "$(dirname "$0")" 2>/dev/null || exit 1; pwd)
[ -f "$EXE_DIR/comfunc.sh" ] && . $EXE_DIR/comfunc.sh

DEF_SITES="www.youtube.com i.ytimg.com discord.com gateway.discord.gg x.com abs.twimg.com
www.instagram.com www.facebook.com www.linkedin.com rutracker.org rutor.info
store.steampowered.com www.nexusmods.com github.com en.wikipedia.org cloudflare.com
nnmclub.to soundcloud.com www.patreon.com signal.org medium.com www.roblox.com proton.me www.twitch.tv"

SUITE_URL="https://raw.githubusercontent.com/hyperion-cs/dpi-checkers/main/ru/tcp-16-20/suite.v2.json"
SUITE_CACHE=/tmp/zapret2.d/diag-suite.json
SUITE_FALLBACK="US.CF-02|Cloudflare|esm.sh
CA.CF-02|Cloudflare|justice.gov
DE.AWS-01|AWS|amplifon.com
SE.AKM-01|Akamai|cdn.apple-mapkit.com
DE.DO-01|DigitalOcean|ui-arts.com
US.CDN77-01|CDN77|cdn.eso.org"

UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/142.0.0.0 Safari/537.36'
WORK=/tmp/zapret2.d/diag.$$
PAR=6
RAW_T=zapret2_diag_raw_$$

cleanup() { rm -rf "$WORK"; [ -n "$YT_RAW_ON" ] && nft delete table inet $RAW_T 2>/dev/null; [ -n "$YT_LOCKED" ] && rm -rf "$YT_LOCK"; }
trap cleanup EXIT INT TERM

command -v curl >/dev/null 2>&1 || { echo "ERROR: curl is not installed"; exit 10; }
mkdir -p "$WORK"

valid_domain()
{
	echo "$1" | grep -qE '^[A-Za-z0-9]([A-Za-z0-9-]{0,62}\.)+([A-Za-z]{2,63}|xn--[A-Za-z0-9-]{1,59})$'
}

domain_list()
{
	local d out=
	[ -z "$1" ] && { echo $DEF_SITES; return 0; }
	for d in $( echo "$1" | tr ',' ' ' ); do
		valid_domain "$d" || { echo "ERROR: bad domain: $d" >&2; return 1; }
		out="$out $d"
	done
	echo $out
}

is_ipv4() { echo "$1" | grep -qE '^[0-9]{1,3}(\.[0-9]{1,3}){3}$'; }

is_fakeip()
{
	case "$1" in 198.18.*|198.19.*) return 0 ;; esac
	return 1
}

resolve_plain()
{
	if [ -n "$DIAG_DNS_TEST" ]; then cat "$DIAG_DNS_TEST/$2/$1" 2>/dev/null; return 0; fi
	nslookup "$1" "$2" 2>/dev/null | awk '/^Name:/ { f = 1 } f && /^Address/ { print $NF }' |
		sed 's/#.*//' | while read -r a; do is_ipv4 "$a" && echo "$a"; done
}

DOH_LIST="cloudflare google adguard nextdns cloudflare-ip google-ip"
doh_url()
{
	case "$1" in
		google)        echo "https://dns.google/resolve" ;;
		google-ip)     echo "https://8.8.8.8/resolve" ;;
		adguard)       echo "https://dns.adguard-dns.com/resolve" ;;
		nextdns)       echo "https://dns.nextdns.io/dns-query" ;;
		cloudflare-ip) echo "https://1.1.1.1/dns-query" ;;
		*)             echo "https://cloudflare-dns.com/dns-query" ;;
	esac
}
DOT_LIST="cloudflare-dns.com:1.1.1.1 dns.google:8.8.8.8 dns.quad9.net:9.9.9.9 dns.adguard-dns.com:94.140.14.14"

resolve_doh()
{
	if [ -n "$DIAG_DNS_TEST" ]; then cat "$DIAG_DNS_TEST/$2/$1" 2>/dev/null; return 0; fi
	curl -s --max-time ${DIAG_DOH_TMO:-6} -H 'accept: application/dns-json' "$( doh_url "$2" )?name=$1&type=A" 2>/dev/null |
		jsonfilter -e '@.Answer[@.type=1].data' 2>/dev/null | while read -r a; do is_ipv4 "$a" && echo "$a"; done
}

dot_ok()
{
	local out
	if [ -n "$DIAG_DNS_TEST" ]; then [ -f "$DIAG_DNS_TEST/dot/$1" ]; return; fi
	out=$( curl -s -o /dev/null --max-time 5 --connect-to "$1:853:$2:853" -w '%{time_appconnect}' "https://$1:853/" 2>/dev/null )
	awk -v t="${out:-0}" 'BEGIN { sub(",", ".", t); exit !(t + 0 > 0) }'
}

first() { echo "$1" | head -n 1; }
oneline() { echo $1; }

probe()
{
	local r i=0
	r=$( probe1 "$1" "$2" 5 )
	while [ $i -lt 2 ]; do
		case "$r" in "IPBLOCK|TCP connect timeout"*) ;; *) break ;; esac
		i=$((i + 1))
		r=$( probe1 "$1" "$2" 3 )
	done
	echo "$r"
}

probe1()
{
	local d=$1 ip=$2 out rc code nc ta size n
	if [ -n "$DIAG_PROBE_DROP" ] && [ -s "$DIAG_PROBE_DROP" ]; then
		n=$( cat "$DIAG_PROBE_DROP" ); n=$(( n - 1 ))
		if [ $n -gt 0 ]; then echo $n > "$DIAG_PROBE_DROP"; else : > "$DIAG_PROBE_DROP"; fi
		echo "IPBLOCK|TCP connect timeout: no response"
		return
	fi
	out=$( curl -4 -s -o /dev/null -A "$UA" --connect-timeout $3 --max-time ${DIAG_TMO:-10} \
		--resolve "$d:443:$ip" -w '%{http_code} %{num_connects} %{time_appconnect} %{size_download} %{redirect_url}' \
		"https://$d/" 2>/dev/null )
	rc=$?
	local target
	read -r code nc ta size target <<EOF
$out
EOF
	code=${code:-000}; nc=${nc:-0}; ta=${ta:-0}; size=${size:-0}
	size=${size%%.*}
	zero() { case "$1" in *[1-9]*) return 1 ;; *) return 0 ;; esac; }
	# A reply proves transport reachability even if the service rejects the request.
	case "$code" in
		400) echo "REJECTED|HTTP 400: HTTPS reached, root request rejected, service availability unknown"; return ;;
		403) echo "DENIED|HTTP 403: access denied"; return ;;
		429) echo "LIMIT|HTTP 429: too many requests"; return ;;
		503) echo "UNAVAILABLE|HTTP 503: service unavailable"; return ;;
		4??|5??) echo "HTTP|HTTP $code"; return ;;
	esac
	case $rc in
		0)
			case "$code" in
				301|302|303|307|308) redirect_result "$code" "$target" "$d" ;;
				204|205) echo "OK|HTTP $code, empty response expected" ;;
				2??) if [ "$size" -gt 0 ]; then echo "OK|HTTP $code, $size bytes"
					else echo "EMPTY|HTTP $code, empty body"; fi ;;
				*) echo "UNKNOWN|HTTP $code" ;;
			esac ;;
		28)
			if [ "$nc" = 0 ]; then echo "IPBLOCK|TCP connect timeout: no response"
			elif zero "$ta"; then echo "TLS|TLS handshake timed out"
			elif [ "$size" -gt 0 ]; then echo "FREEZE|download stopped after $size bytes"
			else echo "SLOW|no body before timeout"; fi ;;
		6) echo "NODNS|no DNS answer" ;;
		7) echo "IPBLOCK|connection refused/unreachable" ;;
		18) echo "FREEZE|incomplete transfer after $size bytes" ;;
		35) echo "TLS|TLS handshake failed" ;;
		52|56) echo "RESET|connection closed or receive error, $size bytes" ;;
		51|60) echo "CERT|certificate verification failed" ;;
		*) echo "UNKNOWN|curl exit code $rc" ;;
	esac
}

# Never follow a redirect or expose its query string in diagnostics.
redirect_result()
{
	local host
	host=$(printf '%s' "$2" | awk -F'[/?#]' '{print tolower($3); exit}' | sed 's/.*@//;s/:.*//;s/[.]$//')
	case "$host" in
		''|*[!a-z0-9.-]*) echo "OK|HTTP $1 redirect, unknown target" ;;
		"$3"|*."$3") echo "OK|HTTP $1 redirect to $host" ;;
		block.*|blocked.*|blacklist.*|zapret.*|warning.rt.ru|*.warning.rt.ru)
			echo "DPI|HTTP $1 redirect to $host, possible block page" ;;
		*) echo "OK|HTTP $1 external redirect to $host" ;;
	esac
}

site_job()
{
	local d=$1 out=$2 r_ips doh_ips r_ip doh_ip res
	{
		r_ips=$( resolve_plain "$d" 127.0.0.1 )
		doh_ips=$( resolve_doh "$d" cloudflare )
		r_ip=$( first "$r_ips" )
		doh_ip=$( first "$doh_ips" )
		echo "$d"
		echo "  DNS router: $( oneline "${r_ips:-none}" )"
		echo "  DNS DoH   : $( oneline "${doh_ips:-none}" )"
		if [ -z "$r_ip" ]; then
			echo "  RESULT NODNS: the router resolver has no IPv4 answer"
		elif is_fakeip "$r_ip"; then
			echo "  RESULT PROXY: fake-IP $r_ip = routed through a proxy (Podkop/sing-box), not zapret"
		else
			res=$( probe "$d" "$r_ip" )
			echo "  $r_ip (router): ${res%%|*} - ${res#*|}"
			verdict=${res%%|*}
			if [ -n "$doh_ip" ] && ! echo "$r_ips" | grep -qx "$doh_ip"; then
				res2=$( probe "$d" "$doh_ip" )
				echo "  $doh_ip (DoH)   : ${res2%%|*} - ${res2#*|}"
				if echo "$verdict" | grep -Eq "^(IPBLOCK|TLS|RESET|CERT)$" && [ "${res2%%|*}" = OK ]; then
					verdict=DNS
					echo "  NOTE: the alternate address worked, check DNS and routing"
				fi
			fi
			echo "  RESULT $verdict"
			case "$verdict" in IPBLOCK|DNS) pin_note "$d" site ;; esac
		fi
	} > "$out" 2>&1
}

run_parallel()
{
	local fn=$1 n=0 i
	shift
	for i in "$@"; do
		n=$((n+1))
		$fn "$i" "$WORK/$n" &
		[ $((n % PAR)) = 0 ] && wait
	done
	wait
	i=0
	while [ $i -lt $n ]; do
		i=$((i+1))
		cat "$WORK/$i"
	done
}

summary()
{
	echo
	echo "===== summary ====="
	grep -h 'RESULT ' "$WORK"/[0-9]* 2>/dev/null | awk '{print $2}' | sort | uniq -c |
		awk '{ printf "  %-7s %s\n", $2, $1 }'
	cat <<-EOT
	  OK      HTTP response received
	  DPI     possible block page
	  REJECTED HTTPS reached, request rejected (HTTP 400)
	  IPBLOCK TCP connection failed, cause undetermined
	  DNS     an alternate address worked
	  TLS / CERT handshake or certificate error
	  RESET / FREEZE connection closed or transfer stopped
	  DENIED / LIMIT / UNAVAILABLE HTTP 403 / 429 / 503
	  EMPTY / SLOW / UNKNOWN insufficient data to establish a cause
	  PROXY   handled by Podkop/sing-box, not by zapret2
	EOT
}

enc_services()
{
	local d enc=
	for d in https-dns-proxy dnsproxy stubby AdGuardHome smartdns dnscrypt-proxy unbound sing-box; do
		pidof $d >/dev/null 2>&1 && enc="$enc $d"
	done
	echo $enc
}

dns_ways()
{
	local s
	# Drain every answer. A short reader (grep -q) breaks the producer on multi-A replies.
	for s in $DOH_LIST; do ( resolve_doh "${DIAG_DOH_PROBE:-example.com}" "$s" > "$WORK/doh.$s" ) & done
	for s in $DOT_LIST; do ( dot_ok "${s%%:*}" "${s#*:}" && : > "$WORK/dot.${s%%:*}" ) & done
	wait
	DOH_OK=
	for s in $DOH_LIST; do
		if [ -s "$WORK/doh.$s" ]; then echo "#dnsdoh|$s|ok"; DOH_OK="$DOH_OK $s"; else echo "#dnsdoh|$s|fail"; fi
	done
	for s in $DOT_LIST; do
		s=${s%%:*}
		if [ -f "$WORK/dot.$s" ]; then echo "#dnsdot|$s|ok"; else echo "#dnsdot|$s|fail"; fi
	done
}

dnsv_job()
{
	local d=$1 r p x= s k=0
	r=$( resolve_plain "$d" 127.0.0.1 )
	p=$( resolve_plain "$d" 8.8.8.8 )
	for s in $DOH_OK; do
		x="$x $( resolve_doh "$d" $s )"
		k=$(( k + 1 )); [ $k -ge 2 ] && break
	done
	echo "$d|$( echo $r | tr ' ' ',' )|$( echo $p | tr ' ' ',' )|$( echo $x | tr ' ' ',' )" > "$2"
}

do_dnsv()
{
	dns_ways > "$WORK/ways"
	cat "$WORK/ways"
	echo "#dnsenc|$( enc_services | tr ' ' ',' )|$( is_gl && echo 1 || echo 0 )"
	run_parallel dnsv_job "$@" > "$WORK/dnsv.raw"
	awk -F'|' '
		function b16(ip,   a) { split(ip, a, "."); return a[1] "." a[2] }
		function priv(ip,   a, x, y) { split(ip, a, "."); x = a[1] + 0; y = a[2] + 0
			return x == 0 || x == 10 || x == 127 || (x == 169 && y == 254) || (x == 192 && y == 168) ||
			       (x == 172 && y >= 16 && y <= 31) || (x == 100 && y >= 64 && y <= 127) }
		function fake(ip,   a) { split(ip, a, "."); return a[1] == 198 && (a[2] == 18 || a[2] == 19) }
		function share(x, y,   A, B, i, j, n, m) {
			n = split(x, A, ","); m = split(y, B, ",")
			for (i = 1; i <= n; i++) for (j = 1; j <= m; j++) if (b16(A[i]) == b16(B[j])) return 1
			return 0 }
		function same(x, y,   A, B, i, j, n, m) {
			n = split(x, A, ","); m = split(y, B, ",")
			for (i = 1; i <= n; i++) for (j = 1; j <= m; j++) if (A[i] == B[j]) return 1
			return 0 }
		{
			N++; d[N] = $1; r[N] = $2; p[N] = $3; x[N] = $4
			n = split($2, R, ",")
			if (!n) v[N] = ($4 != "") ? "nodns" : "unknown"
			else if (fake(R[1])) v[N] = "fakeip"
			else {
				pv = 0; for (i = 1; i <= n; i++) if (priv(R[i])) pv = 1
				if (pv) v[N] = "spoof"
				else if ($4 == "") v[N] = "unknown"
				else if (share($2, $4)) v[N] = "ok"
				else if ($3 != "" && !share($3, $4) && same($2, $3)) v[N] = "spoof"
				else v[N] = "differs"
			}
			if ($3 != "" && $4 != "") { pk++; if (!share($3, $4)) tam = tam (tam == "" ? "" : ",") $1 }
			if (v[N] == "differs" || v[N] == "unknown") {
				delete seen
				for (i = 1; i <= n; i++) if (!(R[i] in seen)) { seen[R[i]] = 1; who[R[i]] = who[R[i]] " " N }
			}
		}
		END {
			for (k = 1; k <= N; k++) {
				if (v[k] == "differs" || v[k] == "unknown") {
					n = split(r[k], R, ","); st = 0
					for (i = 1; i <= n && !st; i++) {
						m = split(who[R[i]], W, " ")
						for (j = 1; j <= m; j++) if (W[j] != k && (x[k] == "" || x[W[j]] == "" || !share(x[k], x[W[j]]))) st = 1
					}
					if (st) v[k] = "stub"
				}
				print d[k] "|" v[k] "|" r[k] "|" x[k] "|" p[k]
			}
			print "#dnsplain|" (pk ? (tam != "" ? "tampered" : "clean") : "unknown") "|" tam
		}' "$WORK/dnsv.raw"
}

dns_text()
{
	awk -F'|' '
		BEGIN { t["ok"] = "OK     the router answers like the encrypted resolvers"
		        t["spoof"] = "SPOOF  the router gives a wrong address: the provider replaces DNS answers"
		        t["nodns"] = "NODNS  the router has no answer, the encrypted resolvers have one"
		        t["stub"] = "STUB   the router gives one address for several domains (a block page?)"
		        t["fakeip"] = "PROXY  the fake address of a proxy (Podkop/sing-box): not zapret2"
		        t["differs"] = "DIFF   another address than the encrypted resolvers (a CDN node, or spoofed)"
		        t["unknown"] = "?      no encrypted resolver answered from here: cannot compare" }
		/^#dnsdoh/ { doh = doh sprintf("  DoH %-14s %s\n", $2, $3 == "ok" ? "answers" : "no answer (blocked or unreachable)"); next }
		/^#dnsdot/ { dot = dot sprintf("  DoT %-27s %s\n", $2 ":853", $3 == "ok" ? "handshake ok" : "no handshake (port 853 blocked?)"); next }
		/^#dnsenc/ { enc = $2; gl = $3; next }
		/^#dnsplain/ { pl = $2; tam = $3; next }
		/^#/ { next }
		{ bad += ($2 == "spoof" || $2 == "nodns" || $2 == "stub")
		  printf "%s\n  %s\n  router: %s   DoH: %s   8.8.8.8 port 53: %s\n", $1, t[$2], ($3 == "" ? "none" : $3), ($4 == "" ? "none" : $4), ($5 == "" ? "none" : $5) }
		END {
			print ""
			print "===== encrypted DNS from this router ====="
			printf "%s%s", doh, dot
			if (pl == "tampered") print "  plain DNS (port 53) to 8.8.8.8: answers replaced for " tam " - another plain DNS server does not help, only DoH/DoT"
			else if (pl == "clean") print "  plain DNS (port 53) to 8.8.8.8: answers like DoH"
			print "  encrypted DNS service on the router: " (enc == "" ? "none running" : enc) (gl == 1 ? " (GL.iNet firmware)" : "")
			if (bad) {
				print ""
				print "The router passes wrong DNS answers on: zapret2 cannot open such sites, and the strategy"
				print "selection finds nothing for them. Make the router resolve through an encrypted server"
				print "that answers above (DoH, or DoT when port 853 gets through):"
				print (gl == 1 ? "  GL.iNet panel: Network - DNS - Encrypted DNS (DNS over HTTPS/TLS)." : "  the package https-dns-proxy sets dnsmasq up by itself; stubby for DoT.")
			}
		}' "$1"
}

tcp1620_job()
{
	local item=$1 out=$2 id prov host alive rc res t0 t1
	id=${item%%|*}; item=${item#*|}; prov=${item%%|*}; host=${item#*|}
	t0=$( date +%s )
	curl -s -o /dev/null -I -A "$UA" --max-time 15 "https://$host/" 2>/dev/null
	rc=$?
	case $rc in 0) alive=yes ;; 28) alive=no ;; *) alive=unknown ;; esac
	curl -s -o /dev/null -A "$UA" --max-time 15 -X POST --data-binary "@$WORK/body" \
		-H 'content-type: application/octet-stream' "https://$host/" 2>/dev/null
	rc=$?
	t1=$( date +%s )
	if [ $rc = 0 ]; then
		res="not detected"
	elif [ $rc = 28 ]; then
		[ $alive = yes ] && res="DETECTED" || res="probably (host did not answer the HEAD either)"
	else
		[ $alive != no ] && res="possible (instant error $rc, the server may reject large bodies)" || res="unlikely (host unreachable)"
	fi
	printf '%-12s %-13s %-30s alive=%-7s 16-20: %s (%ss)\n' "$id" "$prov" "$host" "$alive" "$res" $((t1 - t0)) > "$out"
	echo "RESULT $( echo "$res" | awk '{print $1}' )" >> "$WORK/tcp.res"
}

H()
{
	local o="@$1|$2|$3" a
	shift 3
	for a in "$@"; do o="$o|$( echo $a )"; done
	echo "$o"
}

cfgv() { cfg_file_get_param "$ZAPRET_CONFIG" "$1" 2>/dev/null; }

is_gl() { [ -f /etc/glversion ] || [ -f /etc/config/glconfig ] || [ -d /usr/share/glinet ] || ls /etc/init.d/gl_* >/dev/null 2>&1; }

hw_accel()
{
	local f
	for f in /sys/kernel/debug/hnat/hook_toggle /sys/kernel/debug/mtk_ppe/hook_toggle; do
		[ -r $f ] && grep -qiE 'enabled|^1' $f 2>/dev/null && { echo "MediaTek HNAT"; return 0; }
	done
	[ -d /sys/module/shortcut_fe ] || [ -d /sys/module/shortcut_fe_cm ] || [ -d /sys/module/fast_classifier ] && { echo "Shortcut-FE"; return 0; }
	[ -d /sys/module/ecm ] && { echo "Qualcomm NSS ECM"; return 0; }
	[ "$( uci -q get gl_hw_acc.global.enabled 2>/dev/null )" = 1 ] && { echo "GL.iNet network acceleration"; return 0; }
	return 1
}

share16()
{
	local a b
	for a in $1; do
		for b in $2; do
			[ "${a%.*.*}" = "${b%.*.*}" ] && return 0
		done
	done
	return 1
}

# Read the actual queue numbers, including nft queue ranges and old syntax.
nfq_expected()
{
	awk '
		$1=="table" {table=$2 "/" $3 "/"}
		$1=="chain" {chain=table $2}
		{for(i=1;i<NF;i++) if($i=="queue") {
			j=i+1
			if($j=="flags") j+=2
			if($j=="num" || $j=="to") j++
			if($j !~ /^[0-9]+(-[0-9]+)?$/) continue
			split($j,r,"-"); end=(r[2]=="" ? r[1] : r[2])
			for(q=r[1]+0;q<=end && q<r[1]+256;q++)
				if(!seen[table,q]++) print q,chain
		}}'
}

nfq_health()
{
	local procfile=${DIAG_NFQ_PROC:-/proc/net/netfilter/nfnetlink_queue} q chain depth kd ud missing=
	[ -r "$procfile" ] || { H info nfqunknown -; return 0; }
	nfq_expected < "$WORK/rules" > "$WORK/expected"
	[ -s "$WORK/expected" ] || { H info nfqunknown -; nfq_bound "$(cfgv QNUM)"; return $?; }
	awk 'FILENAME==ARGV[1] {v[$1]=$3 " " $6 " " $7; next}
		{print $1,$2,($1 in v ? v[$1] : "missing")}' "$procfile" "$WORK/expected" > "$WORK/queues"
	# A second table can steer traffic to an otherwise healthy queue.
	nft list ruleset 2>/dev/null | nfq_expected |
		awk -v own="inet/${ZAPRET_NFT_TABLE:-zapret2}/" '
			FILENAME==ARGV[1] {ours[$1]=1;next}
			index($2,own)==1 {next}
			$1 in ours {print "@warn|nfqshared|-|" $1 "|" $2}
			$2~/autotune/ {print "@info|nfqtest|-|" $1}
		' "$WORK/expected" -
	while read -r q chain depth kd ud; do
		if [ "$depth" = missing ]; then
			H warn nfqmissing - "$q" "$chain"
			missing=1
		else
			H info nfqstats - "$q" "$chain" "$depth" "$kd" "$ud"
		fi
	done < "$WORK/queues"
	[ -z "$missing" ]
}

nfq_bound()
{
	local qf=${DIAG_NFQ_PROC:-/proc/net/netfilter/nfnetlink_queue}
	[ -r "$qf" ] || return 0
	awk -v q="$1" '$1 ~ /^[0-9]+$/ && (q=="" || $1==q) {found=1} END{exit !found}' "$qf"
}

health_service()
{
	local run=0 en fwt tbl
	[ -x "$ZAPRET_BASE/nfq2/nfqws2" ] || { H crit notinstalled -; return 1; }
	if [ "$( cfgv FWTYPE )" != iptables ] && command -v nft >/dev/null 2>&1 && ! nft_queue_ok; then
		H crit nokmod kmod
		return 1
	fi
	pidof nfqws2 >/dev/null 2>&1 && run=1
	en=$( cfgv NFQWS2_ENABLE )
	if [ $run = 0 ]; then
		if [ "$en" = 1 ]; then
			H crit stopped start
		else
			H crit disabled -
		fi
		return 1
	fi
	fwt=$( cfgv FWTYPE )
	if [ "$fwt" != iptables ] && command -v nft >/dev/null 2>&1; then
		tbl=${ZAPRET_NFT_TABLE:-zapret2}
		if ! nft list table inet $tbl > "$WORK/rules" 2>/dev/null; then
			H crit notable restart "$tbl" "$( is_gl && echo 1 )"
			return 1
		fi
		if ! grep -qw queue "$WORK/rules"; then
			H crit norules restart "$tbl"
			return 1
		fi
		nfq_health || { H crit nobind restart; return 1; }
	elif ! nfq_bound "$(cfgv QNUM)"; then
		H crit nobind restart
		return 1
	fi
	H ok running -
	return 0
}

health_offload()
{
	local fo foh zfo acc
	fo=$( uci -q get firewall.@defaults[0].flow_offloading )
	foh=$( uci -q get firewall.@defaults[0].flow_offloading_hw )
	zfo=$( cfgv FLOWOFFLOAD ); zfo=${zfo:-donttouch}
	if [ "$fo" = 1 ]; then
		H warn offload-on offload "${foh:-0}"
	elif [ "$zfo" = donttouch ] || [ "$zfo" = none ]; then
		H ok offload-off -
	else
		H ok offload-zapret - "$zfo"
	fi
	if acc=$( hw_accel ); then
		H warn accel - "$acc" "$( is_gl && echo 1 )"
	fi
}

health_ipv6()
{
	local d6 lan6
	d6=$( cfgv DISABLE_IPV6 )
	lan6=$( ip -6 addr show scope global 2>/dev/null | grep -c 'inet6 [23]' )
	if [ "$d6" = 1 ] && [ "$lan6" -gt 0 ]; then
		H warn ipv6 ipv6
	fi
}

health_conflict()
{
	local p found=
	for p in nfqws tpws ciadpi byedpi youtubeUnblock; do
		pidof $p >/dev/null 2>&1 && found="$found $p"
	done
	[ -n "$found" ] && H warn conflict - "$found"
	if [ "$( date +%Y )" -lt 2024 ]; then
		H warn clock - "$( date '+%Y-%m-%d' )"
	fi
}

health_memory()
{
	local rss=0 p v mt ma n=0 f c est
	for p in $( pidof nfqws2 2>/dev/null ); do
		v=$( awk '/^VmRSS:/ { print $2 }' /proc/$p/status 2>/dev/null )
		rss=$(( rss + ${v:-0} ))
	done
	mt=$( awk '/^MemTotal:/ { print $2 }' /proc/meminfo ); ma=$( awk '/^MemAvailable:/ { print $2 }' /proc/meminfo )
	for f in "$ZAPRET_BASE"/ipset/*.txt "$ZAPRET_BASE"/ipset/*.txt.gz; do
		[ -f "$f" ] || continue
		case "$f" in *.gz) c=$( zcat "$f" 2>/dev/null | wc -l ) ;; *) c=$( wc -l < "$f" ) ;; esac
		n=$(( n + ${c:-0} ))
	done
	est=$(( n / 4000 ))
	if [ "${ma:-0}" -lt 20000 ] || [ $(( rss * 3 )) -gt "${mt:-1}" ]; then
		H warn mem-low - $(( rss / 1024 )) $(( ${ma:-0} / 1024 )) $(( ${mt:-0} / 1024 )) $n
	elif [ $n -gt 200000 ] && [ $(( est * 1024 * 3 )) -gt "${mt:-1}" ]; then
		H warn mem-lists - $n $est $(( ${mt:-0} / 1024 ))
	else
		H ok mem-ok - $(( rss / 1024 )) $(( ${ma:-0} / 1024 )) $(( ${mt:-0} / 1024 )) $n
	fi
}

health_dns()
{
	local d plain doh rt spoof= rbad= enc= dns_fix
	for d in ${DIAG_DNS_DOMAINS:-rutracker.org rutor.info}; do
		plain=$( resolve_plain "$d" 8.8.8.8 )
		doh="$( resolve_doh "$d" google ) $( resolve_doh "$d" cloudflare )"
		rt=$( resolve_plain "$d" 127.0.0.1 )
		[ -n "$( echo $doh )" ] || continue
		if [ -n "$plain" ] && ! share16 "$plain" "$doh"; then
			spoof="$spoof $d"
			[ -n "$rt" ] && ! is_fakeip "$( first "$rt" )" && ! share16 "$rt" "$doh" && share16 "$rt" "$plain" && rbad="$rbad $d"
		fi
	done
	enc=$( enc_services )
	if [ -n "$rbad" ]; then
		dns_fix=dns-encrypted
		is_gl && dns_fix=-
		H warn dns-router "$dns_fix" "$rbad" "$( is_gl && echo 1 )"
	elif [ -n "$spoof" ]; then
		H ok dns-isp - "$spoof" "$enc"
	else
		H ok dns-ok -
	fi
}

podkop_user_names()
{
	local s
	for s in $( uci -q show podkop 2>/dev/null | sed -n "s/^podkop\.\([A-Za-z0-9_]*\)\.connection_type='proxy'$/\1/p" ); do
		uci -q get podkop.$s.user_domains_text; uci -q get podkop.$s.custom_domains_text
		uci -q get podkop.$s.user_domains | tr ' ' '\n'; uci -q get podkop.$s.custom_domains | tr ' ' '\n'
	done | tr 'A-Z\r' 'a-z\n' | sed 's/[#;].*$//; s#//.*$##' | tr ', \t' '\n\n\n' | sed 's/^\*\.//; s/^\.//; s/\.$//' | grep -E '^[a-z0-9_-]+(\.[a-z0-9_-]+)*\.[a-z]{2,}$' | head -n ${DIAG_PK_MAX:-6}
}

health_podkop()
{
	local d a bad= n=0
	[ -f /etc/config/podkop ] || return 0
	${DIAG_PK_PIDOF:-pidof} sing-box >/dev/null 2>&1 || return 0
	is_fakeip "$( first "$( resolve_plain fakeip.podkop.fyi 127.0.0.1 )" )" || return 0
	for d in $( podkop_user_names ); do
		a=$( first "$( resolve_plain "$d" 127.0.0.1 )" )
		[ -n "$a" ] || continue
		n=$((n + 1))
		is_fakeip "$a" || bad="$bad $d"
	done
	[ -n "$bad" ] && H warn podkop-list podkop "$bad" $n
	return 0
}

site_round()
{
	local f d r
	run_parallel site_job "$@" >/dev/null
	for f in "$WORK"/[0-9]*; do
		[ -f "$f" ] || continue
		d=$( head -n 1 "$f" ); r=$( sed -n 's/^  RESULT \([A-Z]*\).*/\1/p' "$f" | head -n 1 )
		echo "$d|${r:-ERROR}"
		rm -f "$f"
	done
}

health_sites()
{
	local d r ipb= dpi= dns= frz= rejected= other= ok=0 n=0 pf=-
	site_round ${DIAG_HEALTH_SITES:-www.youtube.com discord.com x.com www.instagram.com www.facebook.com rutracker.org} > "$WORK/hs"
	while IFS='|' read -r d r; do
		n=$((n + 1))
		case "$r" in
			OK|PROXY) ok=$((ok + 1)) ;;
			REJECTED) rejected="$rejected $d" ;;
			IPBLOCK)  ipb="$ipb $d" ;;
			DNS)      dns="$dns $d" ;;
			FREEZE)   frz="$frz $d" ;;
			DPI)      dpi="$dpi $d" ;;
			*)        other="$other $d ($r)" ;;
		esac
	done < "$WORK/hs"
	for d in $ipb $dns; do
		pin_ok "$d" || continue
		[ -n "$( pin_line "$d" | cut -d'|' -f4 | grep -E '^[0-9]' )" ] && pin_on && continue
		pf=pin
	done
	[ -n "$dpi" ] && H warn dpi - "$dpi"
	[ -n "$ipb" ] && H info ipblock $pf "$ipb"
	[ -n "$dns" ] && H warn dnsaddr $pf "$dns"
	[ -n "$frz" ] && H info freeze - "$frz"
	[ -z "$rejected" ] || H info http400 - "$rejected"
	[ -z "$other" ] || H warn sitecause - "$other"
	[ -z "$dpi$ipb$dns$frz$other$rejected" ] && H ok sites-ok - $ok $n
}

do_health()
{
	echo "### Health check ($(date))"
	is_gl && H info glinet - "$( cat /etc/glversion 2>/dev/null )"
	[ ! -s "$YT_RAM.load" ] || H info netload - $(cut -d" " -f1-5 "$YT_RAM.load")
	health_conflict
	if health_service; then
		health_offload
		health_ipv6
		health_memory
		health_dns
		health_podkop
		health_sites
	else
		health_offload
		health_dns
	fi
	echo "### done"
}

do_fix()
{
	local hw
	case "$1" in
		start|restart)
			"$EXE_DIR/safe-apply.sh" apply 0 "$1"
			;;
		offload)
			hw=$( uci -q get firewall.@defaults[0].flow_offloading_hw )
			uci set firewall.@defaults[0].flow_offloading=0
			uci -q delete firewall.@defaults[0].flow_offloading_hw
			uci commit firewall
			uci set $ZAPRET_CFG_SEC.FLOWOFFLOAD=$( [ "$hw" = 1 ] && echo hardware || echo software )
			uci commit $ZAPRET_CFG_NAME
			echo "firewall: flow offloading off; zapret2: FLOWOFFLOAD=$( uci -q get $ZAPRET_CFG_SEC.FLOWOFFLOAD )"
			/etc/init.d/firewall reload >/dev/null 2>&1
			"$EXE_DIR/safe-apply.sh" apply 0 restart
			;;
		kmod)
			if command -v apk >/dev/null 2>&1; then
				apk add kmod-nft-queue || { apk update >/dev/null 2>&1 && apk add kmod-nft-queue; }
			else
				opkg install kmod-nft-queue || { opkg update >/dev/null 2>&1 && opkg install kmod-nft-queue; }
			fi
			nft_queue_ok || { echo "ERROR: kmod-nft-queue could not be installed (no connection to the package server?)"; return 1; }
			echo "kmod-nft-queue installed"
			if pidof nfqws2 >/dev/null 2>&1; then "$EXE_DIR/safe-apply.sh" apply 0 restart; fi
			;;
		dns-encrypted)
			is_gl && { echo "ERROR: use the GL.iNet encrypted DNS settings"; return 1; }
			"$EXE_DIR/encrypted-dns.sh" setup auto || return $?
			while "$EXE_DIR/encrypted-dns.sh" status | grep -q '^BUSY=1$'; do sleep 1; done
			local dns_status dns_rc
			dns_status=$( "$EXE_DIR/encrypted-dns.sh" status )
			printf '%s\n' "$dns_status"
			dns_rc=$( printf '%s\n' "$dns_status" | sed -n 's/^RC=//p' )
			if [ "$dns_rc" != 0 ]; then
				tail -n 20 /tmp/zapret2.d/encrypted-dns.log 2>/dev/null
				return 1
			fi
			;;
		pin)
			rm -f $PIN_OFF
			apply_cron_task_skipcache
			echo "working addresses: on"
			pin_round
			;;
		podkop)
			[ -x /etc/init.d/podkop ] || { echo "ERROR: no Podkop"; return 1; }
			/etc/init.d/podkop restart >/dev/null 2>&1 || { echo "ERROR: Podkop restart failed"; return 1; }
			echo "Podkop restarted"
			;;
		ipv6)
			uci set $ZAPRET_CFG_SEC.DISABLE_IPV6=0
			uci commit $ZAPRET_CFG_NAME
			echo "zapret2: DISABLE_IPV6=0"
			"$EXE_DIR/safe-apply.sh" apply 0 restart
			;;
		*)
			echo "ERROR: unknown fix: $1"; return 2
			;;
	esac
}

WATCH_STATE=/tmp/zapret2.d/watch.state
WATCH_LOG=/etc/zapret2-luci/watch.log
WATCH_DEF="www.youtube.com discord.com x.com rutracker.org"

watch_domains()
{
	local d out=
	for d in $( uci -q get $ZAPRET_CFG_SEC.WATCH_DOMAINS | tr ',' ' ' ); do
		valid_domain "$d" && out="$out $d"
	done
	echo ${out:-$WATCH_DEF}
}

YT_ISP=/tmp/zapret2.d/yt-isp
YT_PORTS=61000-61499
YT_SNI=${DIAG_NEUTRAL_SNI:-iana.org}
YT_VIDEOS=${DIAG_YT_VIDEOS:-jNQXAC9IVRw dQw4w9WgXcQ}
YT_SVC=${DIAG_YT_SVC:-"www.youtube.com|page m.youtube.com|page youtube.com|page youtu.be|links \
i.ytimg.com|thumbs i1.ytimg.com|thumbs i9.ytimg.com|thumbs s.ytimg.com|ytstatic \
yt3.ggpht.com|avatars yt3.googleusercontent.com|avatars lh3.googleusercontent.com|avatars \
fonts.gstatic.com|fonts fonts.googleapis.com|fonts www.gstatic.com|static www.google.com|google \
googleads.g.doubleclick.net|ads static.doubleclick.net|ads accounts.google.com|signin redirector.googlevideo.com|redirector \
youtubei.googleapis.com|app youtube.googleapis.com|app www.googleapis.com|app jnn-pa.googleapis.com|app yt4.ggpht.com|app play.google.com|app"}

yt_class()
{
	if [ "$5" = 0 ]; then echo -
	elif [ "$1" = "$2" ]; then echo open
	elif [ "$1" = 0 ] && [ "$4" = 0 ]; then echo addr
	elif [ "$1" = 0 ]; then echo name
	else echo loss; fi
}

yt_svc()
{
	local ip w="0 0 0" r="0 0 0" u="0 0 0" cl=-
	ip=$( yt_ips "$1" | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' | head -n 1 )
	if [ -z "$ip" ]; then
		echo "$1|$2||0|0|0|0|0|0|0|-" > "$WORK/svc.$1"
		return
	fi
	case "$ip" in
		198.18.*|198.19.*)
			cl=proxy ;;
		*)
			[ -n "$YT_RAW_ON" ] && u=$( yt_hs "$1" "$ip" 3 raw "$YT_SNI" )
			w=$( yt_hs "$1" "$ip" 3 )
			if [ -n "$YT_RAW_ON" ]; then
				r=$( yt_hs "$1" "$ip" 2 raw )
				cl=$( yt_class $r $u )
			fi ;;
	esac
	set -- "$1" "$2" "$ip" $w $r $u
	echo "$1|$2|$3|$4|$5|$6|$7|$8|${10}|${11}|$cl" > "$WORK/svc.$1"
}

yt_row() { local n=$1 a=$2; shift 2; printf '  %-27s %-15s %s\n' "$n" "$a" "$*"; }

yt_raw_up()
{
	local dm
	command -v nft >/dev/null 2>&1 || return 1
	dm=$( cfg_file_get_param "$ZAPRET_CONFIG" DESYNC_MARK 2>/dev/null ); dm=${dm:-0x40000000}
	nft delete table inet $RAW_T 2>/dev/null
	nft -f - <<-EOF || return 1
	add table inet $RAW_T
	add chain inet $RAW_T out { type filter hook output priority -150; }
	add chain inet $RAW_T in { type filter hook prerouting priority -150; }
	add rule inet $RAW_T out tcp sport $YT_PORTS meta mark set meta mark or $dm
	add rule inet $RAW_T in fib daddr type local tcp dport $YT_PORTS meta mark set meta mark or $dm
	EOF
	YT_RAW_ON=1
}

yt_hs()
{
	local ip=$2 n=$3 sni=${5:-$1} i=0 ok=0 sum=0 t lp= k=
	[ "$4" = raw ] && lp="--local-port $YT_PORTS"
	[ "$sni" = "$1" ] || k=-k
	while [ $i -lt $n ]; do
		i=$((i + 1))
		t=$( curl -4 -s -I -o /dev/null $k $DIAG_CURL_OPT $lp --connect-timeout 4 --max-time ${DIAG_TMO:-5} --connect-to "$sni:443:$ip:443" -w '%{time_appconnect}' "https://$sni/" 2>/dev/null )
		t=$( echo "${t:-0}" | awk '{ sub(",", "."); printf "%d", $1 * 1000 }' )
		if [ "$t" -gt 0 ] 2>/dev/null; then ok=$((ok + 1)); sum=$((sum + t)); fi
	done
	[ $ok -gt 0 ] && sum=$(( sum / ok ))
	echo "$ok $n $sum"
}

yt_clusters()
(
	t=$( mktemp -d /tmp/zapret2.d/ytc.XXXXXX ) || exit 0
	i=0
	for v in $( yt_videos ); do
		i=$((i + 1)); sc_api player "$v" > "$t/$i" &
	done
	wait
	i=1
	while [ -f "$t/$i" ]; do
		grep -oE 'mn(=|%3D)sn-[a-z0-9-]+((%2C|,)sn-[a-z0-9-]+)*' "$t/$i" | sed -E 's/^mn(=|%3D)//; s/%2C/ /g; s/,/ /g'
		grep -oE 'rr[0-9]+---sn-[a-z0-9-]+\.googlevideo\.com' "$t/$i" | sed -E 's/^rr[0-9]+---//; s/\.googlevideo\.com$//'
		i=$((i + 1))
	done | tr ' ' '\n' | awk '$0 != "" && !s[$0]++' | head -n 8 | tr '\n' ' '
	rm -rf "$t"
)

YT_NVID=${DIAG_YT_NVID:-12}
yt_videos()
{
	{ for v in $YT_VIDEOS; do echo "$v"; done
	  sc_api next "${YT_VIDEOS%% *}" | grep -oE '"videoId": ?"[A-Za-z0-9_-]{11}"' | sed -E 's/.*"([A-Za-z0-9_-]{11})"$/\1/'
	} | awk 'NF && !s[$0]++' | head -n $YT_NVID
}

yt_servers()
(
	t=$( mktemp -d /tmp/zapret2.d/yts.XXXXXX ) || exit 0
	n=0
	for c in "$@"; do
		n=$((n + 1))
		( i=1
		  while [ $i -le 24 ]; do
			ip=$( yt_ips "rr$i---$c.googlevideo.com" | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' | head -n 1 )
			[ -n "$ip" ] || break
			echo "rr$i---$c.googlevideo.com $ip"
			i=$((i + 1))
		  done ) > "$t/$n" &
	done
	wait
	i=1
	while [ $i -le $n ]; do cat "$t/$i"; i=$((i + 1)); done
	rm -rf "$t"
)

yt_order() { awk '{ i = $1; sub(/---.*/, "", i); sub(/^rr/, "", i); print i " " NR " " $0 }' | sort -n -k1,1 -k2,2 | cut -d' ' -f3-; }

yt_ips()
{
	local r
	r=$( resolve_ips "$1" | grep -E "^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$" )
	if [ -z "$r" ] && [ -f /tmp/zapret2.d/sc.hidden ] && yt_isp "$1"; then r=$( resolve_doh "$1" cloudflare ); [ -n "$r" ] || r=$( resolve_doh "$1" google ); fi
	[ -n "$r" ] && echo "$r"
	return 0
}

yt_isp() { echo "$1" | grep -qE '^(rr[0-9]+---)?sn-[a-z0-9]+-[a-z0-9]+(\.googlevideo\.com)?$'; }

yt_node()
{
	local kind=google w r u
	yt_isp "$1" && kind=isp
	r="0 0 0"; u="0 0 0"
	[ -n "$YT_RAW_ON" ] && u=$( yt_hs "$1" "$2" 3 raw "$YT_SNI" )
	w=$( yt_hs "$1" "$2" 4 )
	[ -n "$YT_RAW_ON" ] && r=$( yt_hs "$1" "$2" 2 raw )
	set -- "$1" "$2" $w $r $u
	echo "$1|$2|$kind|$3|$4|$5|$6|$7|$9|${10}" > "$WORK/yt.$2"
}

YT_LOCK=/tmp/zapret2.d/yt.lock
yt_lock()
{
	local i
	for i in 1 2; do
		mkdir $YT_LOCK 2>/dev/null && { echo $$ > $YT_LOCK/pid; YT_LOCKED=1; return 0; }
		kill -0 "$( cat $YT_LOCK/pid 2>/dev/null )" 2>/dev/null && return 1
		rm -rf $YT_LOCK
	done
	return 1
}

yt_protocols()
{
	local cb opt kind res
	for kind in tls quic; do
		cb=curl; opt=--http1.1
		curl -V 2>/dev/null | grep -q "^Features:.*HTTP2" && opt=--http2
		if [ "$kind" = quic ]; then
			cb=$(curl_h3); opt=--http3-only
			[ -n "$cb" ] || { H info yt-no-h3 -; continue; }
		fi
		if res=$("$cb" -4 -sS "$opt" --connect-timeout 4 --max-time 8 -o /dev/null \
			-w '%{http_code} %{time_starttransfer} %{time_total}' https://www.youtube.com/generate_204 2>/dev/null); then
			set -- $res
			case "$1" in 204) H ok yt-protocol - "$kind" "$2" "$3"; continue ;; esac
		else
			H warn yt-protocol-error - "$kind" "$?"
			continue
		fi
		H warn yt-protocol-failed - "$kind" "$1"
	done
}

do_youtube()
{
	local extra=$1 cl c i d ip m mid src=api ok n
	yt_lock || { echo "ERROR: a YouTube check already runs (it starts by itself after a zapret2 restart too): its findings come within a minute or two"; return 3; }
	echo "### YouTube check ($(date))"
	[ -n "$DIAG_YT_TEST" ] || yt_protocols
	if [ -n "$DIAG_YT_TEST" ]; then m=$( head -n 1 "$DIAG_YT_TEST/map" 2>/dev/null )
	else m=$( curl -4 -s --max-time 8 'https://redirector.googlevideo.com/report_mapping?di=no' 2>/dev/null | head -n 1 ); fi
	mid=$( echo "$m" | sed -n 's/^[0-9a-fA-F.:]* => \([A-Za-z0-9_-]*\).*/\1/p' )
	if [ -n "$mid" ]; then
		if echo "$mid" | grep -qE '^[a-z]{3}[0-9]{2}s[0-9]{2}$'; then H info yt-map-google - "$mid"; else H info yt-map-isp - "$mid"; fi
	fi
	cl=$( yt_clusters )
	[ -n "$cl" ] || src=none
	yt_servers $cl > "$WORK/yt.all"
	cp -f "$WORK/yt.all" /tmp/zapret2.d/yt-all 2>/dev/null
	{
		yt_order < "$WORK/yt.all" | cut -d' ' -f1
		for d in $( echo "$extra" | tr ',' ' ' ); do valid_domain "$d" && echo "$d"; done
	} | awk '!s[$0]++' > "$WORK/yt.names"
	if [ ! -s "$WORK/yt.names" ]; then
		H warn yt-nonames -
		echo "### done"
		return 0
	fi
	[ $src = none ] && H info yt-noapi -
	echo "servers YouTube names for this address: ${cl:-(not told)}"
	for c in $cl; do
		if yt_isp "$c"; then i="provider's cache"; else i=Google; fi
		set -- $( grep -F -- "---$c.googlevideo.com " "$WORK/yt.all" | awk '{ print $2 }' )
		echo "  $c ($i): $# servers - ${*:-no address}"
	done
	yt_raw_up || H info yt-noraw -
	if [ -n "$YT_RAW_ON" ]; then
		ip=$( yt_ips "$YT_SNI" | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' | head -n 1 )
		if [ -n "$ip" ]; then
			set -- $( yt_hs "$YT_SNI" "$ip" 2 raw )
			if [ "$1" = 0 ]; then
				H warn yt-rawbad - "$YT_SNI"
				nft delete table inet $RAW_T 2>/dev/null
				YT_RAW_ON=
			else
				H ok yt-rawok - "$YT_SNI" "$1" "$2"
			fi
		fi
	fi
	: > "$WORK/yt.list"
	while read -r d; do
		ip=$( yt_ips "$d" | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' | head -n 1 )
		[ -n "$ip" ] && ! grep -q " $ip\$" "$WORK/yt.list" && echo "$d $ip" >> "$WORK/yt.list"
	done < "$WORK/yt.names"
	ip=$( resolve_ips www.youtube.com | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' | head -n 1 )
	if [ -n "$ip" ]; then
		set -- $( yt_hs www.youtube.com "$ip" 3 )
		if [ "$1" = "$2" ]; then H ok yt-front - "$3"; else H crit yt-front-bad - "$1" "$2"; fi
	fi
	c=; curl -V 2>/dev/null | grep -qi 'HTTP3' && c=curl
	[ -z "$c" ] && [ -x "$CURL_H3_BIN" ] && c=$CURL_H3_BIN
	if [ -n "$c" ]; then
		if "$c" -4 -s -I -o /dev/null $DIAG_CURL_OPT --http3-only --max-time 5 https://www.youtube.com/ 2>/dev/null; then H ok yt-quic -; else H info yt-quic-closed -; fi
	fi
	head -n 6 "$WORK/yt.list" > "$WORK/yt.use"
	for d in $YT_SVC; do yt_svc "${d%%|*}" "${d#*|}" & done
	while read -r d ip; do yt_node "$d" "$ip" & done < "$WORK/yt.use"
	wait
	echo "hosts of a session: through zapret2 | without it: own name, $YT_SNI = verdict"
	local sok=0 sall=0 l_name= l_open= l_addr= l_unk= l_proxy=
	for d in $YT_SVC; do
		[ -f "$WORK/svc.${d%%|*}" ] || continue
		IFS='|' read -r name pur ip ok n ms ro rn uo un cl < "$WORK/svc.${d%%|*}"
		if [ -z "$ip" ]; then
			yt_row "$name" - "no address"
			H info yt-svc-nodns - "$name" "$pur"
			continue
		fi
		if [ "$cl" = proxy ]; then
			yt_row "$name" "$ip" "a proxy on the router"
			l_proxy="$l_proxy,$name"
			continue
		fi
		if [ "$cl" = - ]; then yt_row "$name" "$ip" "$( printf '%3s %5s ms' "$ok/$n" "$ms" )"
		else yt_row "$name" "$ip" "$( printf '%3s %5s ms | %s %s = %s' "$ok/$n" "$ms" "$ro/$rn" "$uo/$un" "$cl" )"; fi
		sall=$((sall + 1))
		if [ "$ok" = "$n" ]; then
			sok=$((sok + 1))
			case "$cl" in
				name) l_name="$l_name,$name" ;;
				open) l_open="$l_open,$name" ;;
				addr) l_addr="$l_addr,$name" ;;
				*) l_unk="$l_unk,$name" ;;
			esac
		elif [ "$ok" = 0 ]; then H crit yt-svc-dead - "$name" "$ip" "$n" "$pur" "$cl"
		else H warn yt-svc-bad - "$name" "$ip" "$ok" "$n" "$pur" "$cl"; fi
	done
	H ok yt-svc-sum - "$sok" "$sall" "${l_name#,}" "${l_open#,}" "${l_addr#,}" "${l_unk#,}" "${l_proxy#,}"
	echo "video servers: through zapret2 | without it: own name, $YT_SNI"
	: > $YT_NODES.new
	: > $YT_ISP.new
	while read -r d ip; do
		[ -f "$WORK/yt.$ip" ] || continue
		IFS='|' read -r name ip kind wo wn wms ro rn uo un < "$WORK/yt.$ip"
		printf '  %-40s %-15s %-6s %3s %5s ms | %s %s\n' "$name" "$ip" "$kind" "$wo/$wn" "$wms" "$ro/$rn" "$uo/$un"
		if [ "$kind" = isp ]; then
			echo "$name $ip" >> $YT_ISP.new
			if [ "$wo" = "$wn" ]; then H ok yt-cache - "$name" "$wms"; else H warn yt-cache-bad - "$name" "$wo" "$wn"; fi
		elif [ "$rn" != 0 ] && [ "$ro" = "$rn" ]; then
			H ok yt-open - "$name"
		elif [ "$un" != 0 ] && [ "$uo" -lt "$un" ]; then
			echo "$name $ip" >> $YT_NODES.new
			if [ "$wo" = "$wn" ]; then H info yt-addr-ok - "$name" "$wo" "$wn"
			elif [ "$wo" = 0 ]; then H crit yt-addr-dead - "$name" "$wn"
			else H warn yt-addr - "$name" "$wo" "$wn"; fi
		else
			[ "$un" = 0 ] || echo "$name $ip" >> $YT_NODES.new
			if [ "$wo" = "$wn" ]; then H ok yt-name - "$name" "$wms"; else H warn yt-name-bad - "$name" "$wo" "$wn"; fi
		fi
	done < "$WORK/yt.use"
	if [ -s $YT_NODES.new ]; then mv -f $YT_NODES.new $YT_NODES; else rm -f $YT_NODES.new; fi
	while read -r d ip; do yt_isp "$d" && echo "$d $ip"; done < "$WORK/yt.all" >> $YT_ISP.new
	awk '!s[$1]++' $YT_ISP.new > $YT_ISP.new2 2>/dev/null && mv -f $YT_ISP.new2 $YT_ISP.new
	if [ -s $YT_ISP.new ]; then mv -f $YT_ISP.new $YT_ISP; else rm -f $YT_ISP.new; fi
	apply_cron_task_skipcache
	sc_gnets_add $( cat "$WORK"/yt.[0-9]* 2>/dev/null | awk -F'|' '$3 == "google" { print $2 }' )
	echo "the provider's cache and Google's servers, the same videos at the same time:"
	sc_measure switch check > "$WORK/sc.out"
	grep -v '^#' "$WORK/sc.out"
	m=$( grep '^#sc' "$WORK/sc.out" | head -n 1 )
	case "$m" in
		'#sc|'*)      set -- $( echo "${m#?sc|}" | tr '|' ' ' ); H info yt-sc - "$@" ;;
		'#sc-skip|'*) H info yt-sc-skip - "${m#?sc-skip|}" ;;
	esac
	echo "### done"
}

YT_AUTO_ST=/tmp/zapret2.d/ytauto.st
YT_AUTO_LAST=/etc/zapret2-luci/ytauto.last
YT_AUTO_LOG=/tmp/zapret2.d/ytauto.log
YT_AUTO_DAY=86400
DIAG_LAST=${DIAG_LAST:-/tmp/zapret2.d/diag-last}
DIAG_KINDS="health sites dns youtube tcp1620"

do_last()
{
	local k f t best= bt=0
	if [ -n "$1" ]; then
		case " $DIAG_KINDS " in *" $1 "*) ;; *) echo "usage: diag.sh last [health|sites|dns|youtube|tcp1620]"; return 2 ;; esac
		cat "$DIAG_LAST.$1" 2>/dev/null
		return 0
	fi
	for k in $DIAG_KINDS; do
		f=$DIAG_LAST.$k
		[ -s "$f" ] || continue
		t=$( date -r "$f" +%s 2>/dev/null ); t=${t:-0}
		echo "kind|$k|$t"
		case "$k" in health|youtube) [ "$t" -ge "$bt" ] && { bt=$t; best=$k; } ;; esac
	done
	if [ -n "$best" ]; then
		echo "find|$best|$bt"
		grep '^@' "$DIAG_LAST.$best" | sed 's/^/F/'
	fi
	return 0
}

zap_pids()
{
	if [ -n "$DIAG_ZAP_PIDS" ]; then cat "$DIAG_ZAP_PIDS" 2>/dev/null
	else ubus call service list '{"name":"zapret2"}' 2>/dev/null | jsonfilter -e '@.zapret2.instances[*].pid' 2>/dev/null | sort -n; fi |
		tr -s ' \n' '  ' | sed 's/^ //; s/ $//'
}

yt_busy()
{
	local f
	at_running && { echo "a strategy selection runs"; return 0; }
	[ -f /tmp/zapret2.d/blockcheck.pid ] && kill -0 "$( cat /tmp/zapret2.d/blockcheck.pid 2>/dev/null )" 2>/dev/null && { echo "Blockcheck runs"; return 0; }
	[ -d $YT_LOCK ] && kill -0 "$( cat $YT_LOCK/pid 2>/dev/null )" 2>/dev/null && { echo "a YouTube check runs"; return 0; }
	return 0
}

yt_auto_run() { "$EXE_DIR/diag.sh" youtube > $YT_AUTO_LOG.new 2>&1; mv -f $YT_AUTO_LOG.new $YT_AUTO_LOG; }

yt_auto_tick()
{
	local p sp sf ss now last why
	[ -f $YT_AUTO_OFF ] && return 0
	p=$( zap_pids )
	[ -n "$p" ] || return 0
	now=$( pd_now )
	IFS='|' read -r sp sf ss 2>/dev/null < $YT_AUTO_ST
	if [ "$p" != "$sp" ]; then
		echo "$p|$now|pending" > $YT_AUTO_ST
		echo "zapret2 started: the YouTube check waits a minute"
		return 0
	fi
	[ "$ss" = pending ] && [ $(( now - ${sf:-0} )) -ge 60 ] || return 0
	last=$( cat $YT_AUTO_LAST 2>/dev/null )
	if [ $(( now - ${last:-0} )) -lt $YT_AUTO_DAY ]; then
		echo "$p|$sf|done" > $YT_AUTO_ST
		echo "zapret2 started again, but the YouTube check runs by itself once a day at most (the last one: $last)"
		return 0
	fi
	why=$( yt_busy )
	[ -z "$why" ] || { echo "the YouTube check after the restart waits: $why"; return 0; }
	echo "$p|$sf|done" > $YT_AUTO_ST
	mkdir -p "$( dirname $YT_AUTO_LAST )"; echo "$now" > $YT_AUTO_LAST
	zap_log "YouTube check: started by itself after a zapret2 restart (once a day at most)"
	if [ -n "$DIAG_YT_AUTO_FG" ]; then yt_auto_run; else yt_auto_run </dev/null >/dev/null 2>&1 & fi
	echo "the YouTube check started (zapret2 started again)"
}

do_ytauto()
{
	case "$1" in
		status)
			if [ -f $YT_AUTO_OFF ]; then echo "auto|off"; else echo "auto|on"; fi
			[ -s $YT_AUTO_LAST ] && echo "last|$( cat $YT_AUTO_LAST )"
			[ -n "$( yt_busy )" ] && [ -f $YT_AUTO_LOG.new ] && echo "running|1"
			[ -s $YT_AUTO_LOG ] && grep '^@' $YT_AUTO_LOG
			;;
		on)
			rm -f $YT_AUTO_OFF; apply_cron_task_skipcache
			echo "the YouTube check after a zapret2 restart: on" ;;
		off)
			mkdir -p "$( dirname $YT_AUTO_OFF )"; : > $YT_AUTO_OFF; apply_cron_task_skipcache
			echo "the YouTube check after a zapret2 restart: off" ;;
		tick)
			yt_auto_tick ;;
		*)
			echo "usage: diag.sh ytauto status|on|off|tick"; return 2 ;;
	esac
	return 0
}

do_load()
{
	local p a b c x t1 t2 i1 i2 cores
	read -r a b c x < /proc/loadavg 2>/dev/null; echo "load|$a|$b|$c"
	cores=$( grep -c '^processor' /proc/cpuinfo 2>/dev/null ); [ "${cores:-0}" -gt 0 ] || cores=1
	set -- $( head -n 1 /proc/stat ); shift; t1=0; for x in "$@"; do t1=$((t1 + x)); done; i1=$(( $4 + ${5:-0} ))
	for p in $( pidof nfqws2 ); do echo "$p $( awk '{ print $14 + $15 }' /proc/$p/stat 2>/dev/null )"; done > "$WORK/load.p1"
	sleep 1
	set -- $( head -n 1 /proc/stat ); shift; t2=0; for x in "$@"; do t2=$((t2 + x)); done; i2=$(( $4 + ${5:-0} ))
	[ $((t2 - t1)) -gt 0 ] && echo "cpu|$(( 100 * ( (t2 - t1) - (i2 - i1) ) / (t2 - t1) ))|$cores"
	awk '/^MemTotal:/ { t = $2 } /^MemAvailable:/ { a = $2 } END { printf "mem|%d|%d\n", t / 1024, a / 1024 }' /proc/meminfo
	[ -r /proc/sys/net/netfilter/nf_conntrack_count ] && echo "ct|$( cat /proc/sys/net/netfilter/nf_conntrack_count )|$( cat /proc/sys/net/netfilter/nf_conntrack_max 2>/dev/null )"
	while read -r p a; do
		b=$( awk '{ print $14 + $15 }' /proc/$p/stat 2>/dev/null ) || continue
		[ -n "$b" ] || continue
		echo "nfq|$p|$( awk '/^VmRSS:/ { printf "%d", $2 / 1024 }' /proc/$p/status 2>/dev/null )|$(( b - ${a:-$b} ))"
	done < "$WORK/load.p1"
	return 0
}

pre_hs()
{
	local i=0 ok=0 sil=0 sni=${4:-$1} k= t rc
	[ "$sni" = "$1" ] || k=-k
	while [ $i -lt $3 ]; do
		i=$((i + 1))
		t=$( curl -4 -s -I -o /dev/null $k $DIAG_CURL_OPT --local-port $YT_PORTS --connect-timeout 4 --max-time ${DIAG_TMO:-5} \
			--connect-to "$sni:443:$2:443" -w '%{time_appconnect}' "https://$sni/" 2>/dev/null ); rc=$?
		if [ -n "$( echo "${t:-0}" | tr -d '0.,' )" ]; then ok=$((ok + 1))
		elif [ $rc = 28 ]; then sil=$((sil + 1)); fi
	done
	echo "$ok $sil $3"
}

pre_class()
{
	if [ -z "$PRE_RAW" ] || [ "$5" = 0 ]; then echo -
	elif [ "$1" = "$2" ]; then echo open
	elif [ "$1" = 0 ] && [ "$4" = "$5" ]; then echo addr
	elif [ "$1" = 0 ] && [ "$3" -gt 0 ]; then echo name
	elif [ "$1" = 0 ]; then echo refused
	else echo loss; fi
}

pre_one()
{
	local d=$1 ip u r
	ip=
	if [ -n "$DIAG_PRE_MAP" ]; then
		ip=$(awk -F'|' -v d="$d" '$1==d && $2~/^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ {print $2; exit}' "$DIAG_PRE_MAP")
	fi
	[ -n "$ip" ] || ip=$( yt_ips "$d" | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' | head -n 1 )
	if [ -z "$ip" ]; then echo "#pre|$d||0|0|0|0|0|nodns" > "$WORK/pre.$d"; return; fi
	case "$ip" in 198.18.*|198.19.*) echo "#pre|$d|$ip|0|0|0|0|0|proxy" > "$WORK/pre.$d"; return ;; esac
	u="0 0 0"; r="0 0 0"
	if [ -n "$PRE_RAW" ]; then
		u=$( pre_hs "$d" "$ip" 3 "$YT_SNI" )
		r=$( pre_hs "$d" "$ip" 2 )
	fi
	set -- $r $u
	echo "#pre|$d|$ip|$1|$3|$4|$5|$6|$( pre_class $1 $3 $4 $5 $6 )" > "$WORK/pre.$d"
	[ "$( pre_class $1 $3 $4 $5 $6 )" = addr ] && pin_note "$d" pre
}

pre_yt()
{
	local kind=google u="0 0 0" r="0 0 0" cl
	yt_isp "$1" && kind=isp
	if [ -n "$PRE_RAW" ]; then
		[ $kind = google ] && u=$( pre_hs "$1" "$2" 3 "$YT_SNI" )
		r=$( pre_hs "$1" "$2" 2 )
	fi
	set -- "$1" "$2" $r $u
	if [ $kind = isp ]; then cl=cache; else cl=$( pre_class $3 $5 $6 $7 $8 ); fi
	echo "#pre-yt|$1|$2|$kind|$3|$5|$6|$7|$8|$cl" > "$WORK/prey.$2"
}

do_precheck()
{
	local doms=$1 yt=$2 d ip c n=0
	PRE_RAW=
	if yt_raw_up; then
		ip=$( yt_ips "$YT_SNI" | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' | head -n 1 )
		set -- 0 0 0
		[ -n "$ip" ] && set -- $( yt_hs "$YT_SNI" "$ip" 2 raw )
		if [ "$1" = 0 ]; then echo "#prectl|bad|$YT_SNI"; else echo "#prectl|ok|$1|$2"; PRE_RAW=1; fi
	else
		echo "#prectl|none"
	fi
	: > "$WORK/pre.list"
	for d in $( echo "$doms" | tr ',' ' ' ); do
		d=${d%%/*}
		valid_domain "$d" || continue
		grep -qxF "$d" "$WORK/pre.list" && continue
		n=$((n + 1)); [ $n -le 40 ] || break
		echo "$d" >> "$WORK/pre.list"
	done
	: > "$WORK/prey.use"
	: > "$WORK/prey.all"
	if [ "$yt" = youtube ]; then
		yt_servers $( yt_clusters ) > "$WORK/prey.all"
		yt_order < "$WORK/prey.all" | while read -r d ip; do
			grep -q " $ip\$" "$WORK/prey.use" || echo "$d $ip" >> "$WORK/prey.use"
		done
		head -n 6 "$WORK/prey.use" > "$WORK/prey.u6"; mv -f "$WORK/prey.u6" "$WORK/prey.use"
	fi
	while read -r d; do pre_one "$d" & done < "$WORK/pre.list"
	while read -r d ip; do pre_yt "$d" "$ip" & done < "$WORK/prey.use"
	wait
	while read -r d; do cat "$WORK/pre.$d" 2>/dev/null; done < "$WORK/pre.list"
	while read -r d ip; do cat "$WORK/prey.$ip" 2>/dev/null; done < "$WORK/prey.use"
	[ -s "$WORK/prey.use" ] && sc_gnets_add $( cat "$WORK"/prey.[0-9]* 2>/dev/null | awk -F'|' '$1 == "#pre-yt" && $4 == "google" { print $3 }' )
	if [ -s "$WORK/prey.use" ]; then
		{ awk -F'|' '$1 == "#pre-yt" && $4 == "isp" { print $2, $3 }' "$WORK"/prey.[0-9]* 2>/dev/null
		  while read -r d ip; do yt_isp "$d" && echo "$d $ip"; done < "$WORK/prey.all"; } | awk '!s[$1]++' > $YT_ISP.new
		if [ -s $YT_ISP.new ]; then mv -f $YT_ISP.new $YT_ISP; else rm -f $YT_ISP.new; fi
	fi
	return 0
}

SC_DEVS=/etc/zapret2-luci/skipcache.devices
FF_DEVS=/etc/zapret2-luci/fastfail.devices

dev_kind()
{
	if echo "$1" | grep -qE '^([0-9]{1,3}\.){3}[0-9]{1,3}(/([0-9]|[12][0-9]|3[0-2]))?$'; then
		echo "${1%%/*}" | awk -F. '{ for (i = 1; i <= 4; i++) if ($i + 0 > 255) exit 1 }' && echo 4
	elif echo "$1" | grep -qiE '^([0-9a-f]{2}[:-]){5}[0-9a-f]{2}$'; then
		echo m
	elif echo "$1" | grep -qiE '^[0-9a-f:]*:[0-9a-f:]*(/([0-9]|[1-9][0-9]|1[01][0-9]|12[0-8]))?$'; then
		echo 6
	fi
}

pd_now() { echo "${DIAG_TEST_NOW:-$( date +%s )}"; }

pd_re() { echo "$1" | sed 's/[.*]/\\&/g'; }

pd_line() { grep "^$( pd_re "$2" )|" "$1" 2>/dev/null | head -n 1; }

pd_others() { local m; m=$( pd_line "$1" '*' | cut -d'|' -f2 ); echo "${m:-auto}"; }

pd_mode() { local m; m=$( pd_line "$1" "$2" | cut -d'|' -f2 ); case "$m" in on|off|auto) echo "$m" ;; *) pd_others "$1" ;; esac; }

pd_state()
{
	local m s
	m=$( pd_mode "$1" "$2" )
	case "$m" in
		on|off) echo "$m" ;;
		*) s=$( pd_line "$1" "$2" | cut -d'|' -f3 ); [ "$s" = off ] && echo off || echo on ;;
	esac
}

pd_set()
{
	local f=$1
	mkdir -p "$( dirname "$f" )"
	{ grep -v "^$( pd_re "$2" )|" "$f" 2>/dev/null; [ "$3" = default ] || echo "$2|$3|$4|$( pd_now )|$5|$6"; } > "$f.new"
	{ grep -v '^\*|' "$f.new"; grep '^\*|' "$f.new"; } > "$f"
	rm -f "$f.new"
}

pd_devices()
{
	{
		grep -v '^\*|' "$1" 2>/dev/null | cut -d'|' -f1
		if [ -n "$DIAG_SC_HOSTS" ]; then cat "$DIAG_SC_HOSTS" 2>/dev/null
		elif [ -x "$EXE_DIR/devices.sh" ]; then "$EXE_DIR/devices.sh" hosts 2>/dev/null | awk -F'|' '$1 == "host" && $2 != "" { print $2 }'; fi
	} | tr 'A-F-' 'a-f:' | awk 'NF && !s[$0]++'
}

pd_ips()
{
	case "$( dev_kind "$1" )" in
		4) echo "$1" ;;
		m)
			if [ -n "$DIAG_SC_HOSTIPS" ]; then awk -v M="$1" '$1 == M { print $2 }' "$DIAG_SC_HOSTIPS" 2>/dev/null
			elif [ -x "$EXE_DIR/devices.sh" ]; then "$EXE_DIR/devices.sh" hosts 2>/dev/null | awk -F'|' -v M="$1" '$1 == "host" && tolower($2) == M { n = split($4, a, ","); for (i = 1; i <= n; i++) print a[i] }'; fi ;;
	esac
}

pd_match()
{
	case "$( dev_kind "$1" )" in
		m) echo "ether saddr $1" ;;
		4) echo "ip saddr $1" ;;
	esac
}

pd_status()
{
	local e l
	echo "default|$( pd_others "$1" )"
	pd_devices "$1" | while read -r e; do
		l=$( pd_line "$1" "$e" )
		echo "dev|$e|$( echo "$l" | cut -d'|' -f2 | sed 's/^$/-/' )|$( pd_mode "$1" "$e" )|$( pd_state "$1" "$e" )|$( echo "$l" | cut -d'|' -f4 )|$( echo "$l" | cut -d'|' -f5 )"
	done
}

pd_setmode()
{
	local f=$1 e=$2
	[ "$e" = others ] && e='*'
	if [ "$e" != '*' ]; then
		case "$( dev_kind "$e" )" in m|4) ;; *) echo "ERROR: not a MAC or an IPv4 address: $e"; return 2 ;; esac
		e=$( echo "$e" | tr 'A-F-' 'a-f:' )
	fi
	case "$3" in
		on|off) pd_set "$f" "$e" "$3" "$3" "" ;;
		auto)   pd_set "$f" "$e" auto on "$4" ;;
		default)
			[ "$e" = '*' ] && { pd_set "$f" '*' default; return 0; }
			pd_set "$f" "$e" - on "$4" ;;
		*) echo "usage: ... mode <entry|others> on|off|auto|default"; return 2 ;;
	esac
	return 0
}

GVN_T=zapret2_luci_gvn
GVN_DROP=zapret2-luci-gvn.conf
GVN_NETS=${DIAG_GVN_NETS:-/usr/share/zapret2-luci/google-nets4.txt}
GVN_STAMP=/tmp/zapret2.d/gvn.stamp
GVN_REFUSED=/tmp/zapret2.d/gvn.refused
GVN_FEED=/tmp/zapret2.d/gvn.feed
GVN_HOSTS=${DIAG_GVN_HOSTS:-/tmp/hosts/zapret2-luci-gvban}
GVN_VER=4
GV_G=0x00200000
GV_C=0x00100000
SC_HIDE=/etc/zapret2-luci/skipcache.hide
SC_ALT=/etc/zapret2-luci/skipcache.alt
SC_ALT_AGE=${DIAG_ALT_AGE:-604800}
SC_HIDDEN=/tmp/zapret2.d/sc.hidden

gvn_ready() { [ -f $GVN_FEED ] && nft list chain inet $GVN_T luci_gvmark >/dev/null 2>&1; }

gvn_nftset() { if [ -n "$DIAG_GVN_DNSMASQ" ]; then echo "$DIAG_GVN_DNSMASQ"; else dnsmasq --version 2>/dev/null; fi | grep -qiE '(^|[[:space:]])nftset([[:space:]]|$)'; }

gvn_dirs()
{
	if [ -n "$DIAG_GVN_CONFDIR" ]; then echo "$DIAG_GVN_CONFDIR"; return 0; fi
	sed -n 's/^[[:space:]]*conf-dir=\([^,]*\).*/\1/p' /tmp/etc/dnsmasq.conf.* 2>/dev/null | sort -u
}

gvn_restart() { if [ -n "$DIAG_GVN_CALLS" ]; then echo "dnsmasq restart" >> "$DIAG_GVN_CALLS"; return 0; fi; /etc/init.d/dnsmasq restart >/dev/null 2>&1; }

gvn_up()
{
	local i
	[ -n "$DIAG_GVN_CALLS" ] && return 0
	for i in 1 2 3 4 5 6 7 8 9 10; do sleep 1; pidof dnsmasq >/dev/null && return 0; done
	return 1
}

C6_UC=${DIAG_C6_UC:-/usr/share/zapret2-luci/cache6.uc}
C6_MAP=/etc/zapret2-luci/cache6.map
C6_OFF=/etc/zapret2-luci/cache6.off
C6_PID=/tmp/zapret2.d/c6.pid
C6_STAT=/tmp/zapret2.d/c6.stat
C6_ARGS=/tmp/zapret2.d/c6.args
C6_AT=/tmp/zapret2.d/c6.at
C6_PORT0=18500
C6_EVERY=${DIAG_C6_EVERY:-3600}
C6_MAX=24
C6_NAMES=/etc/zapret2-luci/cache6.names
C6_LEARN=/tmp/zapret2.d/c6.learn
C6_NO6=/tmp/zapret2.d/c6.no6
C6_LPORT=18499
SC_NOOPEN=/etc/zapret2-luci/skipcache.noopen
SC_OPENED=/etc/zapret2-luci/skipcache.opened
SC_OPENV=/etc/zapret2-luci/skipcache.openv
SC_OPENW=/tmp/zapret2.d/sc.openw
SC_OPEN_N=${DIAG_OPEN_N:-3}
SC_OPEN_WAIT=${DIAG_OPEN_WAIT:-600}
SC_GAIN=/etc/zapret2-luci/skipcache.gain
SC_GAIN_N=${DIAG_GAIN_N:-30}
SC_GAIN_R=${DIAG_GAIN_R:-6}
SC_GAIN_T=${DIAG_GAIN_T:-3600}

c6_sock() { if [ -n "$DIAG_C6_SOCK" ]; then [ "$DIAG_C6_SOCK" = 1 ]; return; fi; [ -f "$C6_UC" ] && ucode -l socket -e 'exit(0)' >/dev/null 2>&1; }

c6_wan6() { if [ -n "$DIAG_C6_WAN6" ]; then [ "$DIAG_C6_WAN6" = 1 ]; return; fi; ip -6 route show default 2>/dev/null | grep -q .; }

c6_aaaa()
{
	if [ -n "$DIAG_DNS_TEST" ]; then cat "$DIAG_DNS_TEST/aaaa/$1" 2>/dev/null; return 0; fi
	curl -s --max-time ${DIAG_DOH_TMO:-6} -H 'accept: application/dns-json' "$( doh_url ${2:-google} )?name=$1&type=AAAA" 2>/dev/null |
		jsonfilter -e '@.Answer[@.type=28].data' 2>/dev/null | grep -E '^[0-9a-fA-F:]+$' | head -n 1
}

c6_reach()
{
	if [ -n "$DIAG_C6_REACH" ]; then echo "$DIAG_C6_REACH" | grep -qw "$2"; return; fi
	[ "$( curl -s -o /dev/null --max-time 5 --resolve "$1:443:[$2]" -w '%{http_code}' "https://$1/generate_204" 2>/dev/null )" = 204 ]
}

c6_build()
{
	local d ip a n=0
	{ cat $YT_ISP 2>/dev/null; cat $C6_NAMES 2>/dev/null; } | awk 'NF == 2 && !s[$1]++' > "$WORK/c6.src"
	[ -s "$WORK/c6.src" ] || return 0
	: > "$WORK/c6.map"; : > "$WORK/c6.no6"
	while read -r d ip; do
		is_ipv4 "$ip" || continue
		grep -q "^$ip " "$WORK/c6.map" && continue
		a=
		if [ $n -lt $C6_MAX ]; then a=$( c6_aaaa "$d" google ); [ -n "$a" ] || a=$( c6_aaaa "$d" cloudflare ); fi
		if [ -n "$a" ] && c6_reach "$d" "$a"; then
			echo "$ip $a" >> "$WORK/c6.map"
			n=$((n + 1))
		else
			echo "$ip" >> "$WORK/c6.no6"
		fi
	done < "$WORK/c6.src"
	if [ -s "$WORK/c6.map" ]; then
		cmp -s "$WORK/c6.map" $C6_MAP || { mkdir -p "$( dirname $C6_MAP )"; cp "$WORK/c6.map" $C6_MAP; }
	fi
	sort -u "$WORK/c6.no6" > $C6_NO6.new && mv -f $C6_NO6.new $C6_NO6
	return 0
}

c6_innets() { [ -s $SC_NETS ] && grep -qx "$( sc_net24 "$1" )" $SC_NETS; }

c6_learn()
{
	local d c n
	[ -s $C6_LEARN ] || return 1
	mv -f $C6_LEARN "$WORK/c6.learn" 2>/dev/null || return 1
	: > "$WORK/c6.cl"
	sort -u "$WORK/c6.learn" | head -n 16 | while read -r d; do
		yt_isp "$d" || continue
		case "$d" in rr*---*.googlevideo.com) ;; *) continue ;; esac
		cat $YT_ISP $C6_NAMES 2>/dev/null | grep -q "^$d " && continue
		c=${d#*---}; c=${c%.googlevideo.com}
		grep -qx "$c" "$WORK/c6.cl" || echo "$c" >> "$WORK/c6.cl"
	done
	[ -s "$WORK/c6.cl" ] || return 1
	yt_servers $( head -n 4 "$WORK/c6.cl" ) | while read -r d ip; do c6_innets "$ip" && echo "$d $ip"; done > "$WORK/c6.new"
	[ -s "$WORK/c6.new" ] || return 1
	n=$( grep -c . "$WORK/c6.new" )
	mkdir -p "$( dirname $C6_NAMES )"
	{ cat "$WORK/c6.new"; cat $C6_NAMES 2>/dev/null; } | awk 'NF == 2 && !s[$1]++' | head -n 64 > $C6_NAMES.new && mv -f $C6_NAMES.new $C6_NAMES
	zap_log "YouTube cache: a device went to cache servers the YouTube check had not found ($( head -n 4 "$WORK/c6.cl" | tr '\n' ' ' | sed 's/ $//' ): $n servers) - they are asked for IPv6 now"
	return 0
}

c6_args() { awk -v P=$C6_PORT0 -v L="L$C6_LPORT=$C6_LEARN" 'NF == 2 { n++; printf "%s%d=%s %d@6=%s", (n > 1 ? " " : ""), P + n, $2, P + 100 + n, $1 } END { if (n) printf " %s", L }' $C6_MAP 2>/dev/null; }

c6_alive() { [ -s $C6_PID ] && kill -0 "$( cat $C6_PID )" 2>/dev/null; }

c6_active() { [ -s $C6_MAP ] && [ -s $C6_ARGS ] && c6_alive; }

c6_stop()
{
	if c6_alive; then kill "$( cat $C6_PID )" 2>/dev/null; zap_log "YouTube cache: the relay to the cache over IPv6 is stopped"; fi
	rm -f $C6_PID $C6_ARGS $C6_STAT "$C6_STAT.clients" "$C6_STAT.clients.new"
}

c6_wanted()
{
	[ -f $C6_OFF ] && return 1
	sc_wanted || return 1
	c6_sock && c6_wan6
}

c6_nets6() { awk 'NF == 2 { n = split($2, a, ":"); if (n >= 4) { p = a[1] ":" a[2] ":" a[3]; if (a[4] != "") p = p ":" a[4]; print p "::/64" } }' $C6_MAP 2>/dev/null | sort -u | tr '\n' ',' | sed 's/,$//'; }

c6_apply()
{
	local args now last signature
	if ! c6_wanted; then c6_stop; return 0; fi
	now=$( pd_now ); last=$( cat $C6_AT 2>/dev/null )
	c6_learn && last=0
	if [ ! -s $C6_MAP ] || [ $(( now - ${last:-0} )) -ge $C6_EVERY ]; then
		echo "$now" > $C6_AT
		c6_build
	fi
	args=$( c6_args )
	if [ -z "$args" ]; then c6_stop; return 0; fi
	# Package timestamps can predate the running process after an upgrade.
	signature="$(md5sum "$C6_UC" 2>/dev/null | cut -c1-32) $args"
	if c6_alive && [ "$( cat $C6_ARGS 2>/dev/null )" = "$signature" ]; then return 0; fi
	c6_alive && kill "$( cat $C6_PID )" 2>/dev/null
	rm -f $C6_PID "$C6_STAT.clients"
	if [ -n "$DIAG_C6_CALLS" ]; then
		echo "start $args" >> "$DIAG_C6_CALLS"; sleep 600 & echo $! > $C6_PID
	else
		start-stop-daemon -S -b -m -p $C6_PID -x /usr/bin/ucode -- "$C6_UC" $C6_STAT $args
	fi
	echo "$signature" > $C6_ARGS
	zap_log "YouTube cache: a device's connection to a cache server is carried on to the same server over IPv6 ($( grep -c . $C6_MAP ) servers) - the cache sees another address than the one in the player's link and sends the player to Google's servers itself"
	return 0
}

c6_sig() { if c6_active; then cat $C6_MAP $C6_NO6 2>/dev/null | md5sum | cut -c1-32; else echo off; fi; }

sc_open_cnt()
{
	if [ -n "$DIAG_OPEN_CNT" ]; then case "$1" in op) echo "${DIAG_OPEN_CNT% *}" ;; *) echo "${DIAG_OPEN_CNT#* }" ;; esac; return 0; fi
	nft list chain inet $SC_T luci_screfuse 2>/dev/null | awk -v C="|$1\"" 'index($0, C) { for (i = 1; i < NF; i++) if ($i == "counter" && $(i + 1) == "packets") n += $(i + 2) } END { print n + 0 }'
}

sc_open_judge()
{
	local op od t now
	ff_self && ! ff_hand open || return 0
	now=$( sc_now )
	if [ -f $SC_NOOPEN ]; then
		[ -s $SC_OPENV ] || return 0
		t=$( cut -d'|' -f2 $SC_OPENV )
		[ $(( now - ${t:-0} )) -ge $FF_RETEST ] 2>/dev/null || return 0
		rm -f $SC_NOOPEN $SC_OPENV $SC_OPENW
		zap_log "YouTube speed-up (automatic): the cache for a stuck player did not help a week ago - tested again"
		return 0
	fi
	gvn_ready || [ -n "$DIAG_OPEN_CNT" ] || return 0
	op=$( sc_open_cnt op ); od=$( sc_open_cnt od )
	if [ "$op" -lt $SC_OPEN_N ] || [ "$od" != 0 ]; then rm -f $SC_OPENW; return 0; fi
	t=$( cat $SC_OPENW 2>/dev/null )
	[ -n "$t" ] || { echo "$now" > $SC_OPENW; return 0; }
	[ $(( now - t )) -ge $SC_OPEN_WAIT ] 2>/dev/null || return 0
	mkdir -p "$( dirname $SC_NOOPEN )"; : > $SC_NOOPEN; rm -f $SC_OPENED $SC_OPENW
	echo "off|$now|$op|$od" > $SC_OPENV
	zap_log "YouTube speed-up (automatic): the cache for a stuck player switched off - opened $op times and no video came from the cache to such a device; tested again in a week"
	return 0
}

sc_open_status()
{
	sc_wanted || return 0
	if [ -f $SC_NOOPEN ] && [ -s $SC_OPENV ]; then echo "open|nogain|$( cut -d'|' -f2- $SC_OPENV )"
	elif [ -f $SC_NOOPEN ]; then echo "open|off"
	elif ! gvn_ready; then echo "open|noname"
	else echo "open|on|$( nft list set inet $SC_T scopen 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+' | sort -u | grep -c . )|$( sc_open_cnt op )|$( sc_open_cnt od )"; fi
}

c6_status()
{
	sc_wanted || return 0
	if [ -f $C6_OFF ]; then echo "via6|off"
	elif ! c6_sock; then echo "via6|nosock"
	elif ! c6_wan6; then echo "via6|nowan6"
	elif c6_active; then echo "via6|on|$( grep -c . $C6_MAP )|$( cut -d' ' -f2-4 $C6_STAT 2>/dev/null | tr ' ' '|' )"
	elif [ ! -s $C6_MAP ]; then echo "via6|nocache6"
	else echo "via6|wait"; fi
}

sc_hide_can() { if [ -n "$DIAG_GVN_DNSMASQ" ]; then case "$DIAG_GVN_DNSMASQ" in *no-bogus*) return 1 ;; esac; return 0; fi; dnsmasq --test --conf-file=/dev/null --bogus-nxdomain=192.0.2.0/24 >/dev/null 2>&1; }

sc_hide_mode()
{
	[ -f $SC_HIDE ] || { echo ${DIAG_HIDE_DEF:-auto}; return; }
	case "$( head -n 1 $SC_HIDE 2>/dev/null )" in off) echo off ;; auto) echo auto ;; *) echo on ;; esac
}

sc_hide_alt()
{
	local s now t o
	s=$( sc_sum_raw 2>/dev/null | awk -F'|' '{ s += $7 } END { print s + 0 }' )
	now=$( sc_now )
	set -- $( cat $SC_ALT 2>/dev/null ); t=${1:-0}; o=$2
	if [ "$s" -ge 3 ] && [ "$s" != "$o" ]; then mkdir -p "$( dirname $SC_ALT )"; echo "$now $s" > $SC_ALT; t=$now; fi
	[ $(( now - t )) -lt $SC_ALT_AGE ] 2>/dev/null
}

sc_hide_pending()
{
	sc_sum 2>/dev/null | awk -F'|' '$1 != "open" && $2 + $3 + $7 + $8 > 0 && $5 + 0 == 0 { f = 1 } END { exit !f }'
}

sc_gain_now()
{
	sc_sum 2>/dev/null | awk -F'|' '$1 != "open" { r += $7 + $8; g += $6 } END { printf "%d %d\n", r, g }'
}

sc_gain_step()
{
	local st t r0 g0 r g now dr dg
	[ "$( sc_hide_mode )" = auto ] || return 0
	sc_wanted || return 0
	c6_active && return 0
	now=$( sc_now )
	set -- $( sc_gain_now ); r=${1:-0}; g=${2:-0}
	st=; t=0; r0=0; g0=0
	[ -s $SC_GAIN ] && IFS='|' read -r st t r0 g0 < $SC_GAIN
	case "$st" in
		g|n)
			[ $(( now - ${t:-0} )) -ge $FF_RETEST ] 2>/dev/null || return 0
			zap_log "YouTube cache names (automatic): measured again whether hiding them is worth it - the names are resolved meanwhile"
			st=
			;;
	esac
	if [ "$st" != m ] || [ "$r" -lt "${r0:-0}" ] || [ "$g" -lt "${g0:-0}" ] || [ $(( now - ${t:-0} )) -ge $FF_RETEST ]; then
		mkdir -p "$( dirname $SC_GAIN )"; echo "m|$now|$r|$g" > $SC_GAIN
		return 0
	fi
	dr=$(( r - r0 )); dg=$(( g - g0 ))
	[ "$dg" -ge $SC_GAIN_N ] && [ $(( now - t )) -ge $SC_GAIN_T ] || return 0
	if [ "$dr" -ge $SC_GAIN_R ]; then
		echo "g|$now|$dr|$dg" > $SC_GAIN
		zap_log "YouTube cache names (automatic): hiding them is worth it - the cache was refused $dr times in $dg video connections (1-4 s for the player each time); measured again in a week"
	else
		echo "n|$now|$dr|$dg" > $SC_GAIN
		zap_log "YouTube cache names (automatic): hiding them would bring nothing - the cache was refused $dr times in $dg video connections; measured again in a week"
	fi
	return 0
}

sc_hide_gain() { [ "$( cut -d'|' -f1 $SC_GAIN 2>/dev/null )" = g ]; }

sc_hide_wanted()
{
	local e
	case "$( sc_hide_mode )" in off) return 1 ;; auto) sc_hide_alt || return 1; sc_hide_pending && return 1; sc_hide_gain || return 1 ;; esac
	[ -n "$( sc_opened 2>/dev/null )" ] && return 1
	c6_active && return 1
	[ -s $SC_NETS ] || return 1
	[ "$( pd_state $SC_MODES "*" )" = on ] || return 1
	for e in $( pd_devices $SC_MODES ); do [ "$( pd_state $SC_MODES "$e" )" = on ] || return 1; done
	return 0
}

sc_hide_text() { grep -E "^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+(/[0-9]+)?$" $SC_NETS 2>/dev/null | sort -u | sed "s/^/bogus-nxdomain=/"; }

gvn_dropin_text()
{
	if [ -n "$GVN_NF" ]; then
		echo "nftset=/googlevideo.com/6#inet#$GVN_T#gvdns6"
		echo "nftset=/googlevideo.com/4#inet#$GVN_T#gvdns4"
		echo "nftset=/redirector.googlevideo.com/manifest.googlevideo.com/4#inet#$GVN_T#gvskip4"
	fi
	[ -n "$GVN_HIDE" ] && sc_hide_text
	return 0
}

gvn_dropin()
{
	local d c=0 txt was=
	txt=$( gvn_dropin_text )
	[ -f $SC_HIDDEN ] && was=1
	for d in $( gvn_dirs ); do
		if [ "$1" = on ]; then
			[ -d "$d" ] || continue
			[ "$( cat "$d/$GVN_DROP" 2>/dev/null )" = "$txt" ] && continue
			echo "$txt" > "$d/$GVN_DROP"; chmod 644 "$d/$GVN_DROP"; c=1
		elif [ -f "$d/$GVN_DROP" ]; then
			rm -f "$d/$GVN_DROP"; c=1
		fi
	done
	if [ "$1" = on ] && [ -n "$GVN_HIDE" ]; then : > $SC_HIDDEN; else rm -f $SC_HIDDEN; fi
	[ $c = 1 ] || return 0
	gvn_restart
	if [ "$1" = on ] && ! gvn_up; then
		for d in $( gvn_dirs ); do rm -f "$d/$GVN_DROP"; done
		gvn_restart
		: > $GVN_REFUSED
		rm -f $SC_HIDDEN
		zap_log "YouTube cache: dnsmasq did not start with the list of the video servers (nftset) - taken out again, the servers are told by the networks the YouTube check found"
		return 1
	fi
	[ "$1" = on ] && [ -n "$GVN_NF" ] && zap_log "YouTube cache: dnsmasq lists the address of every *.googlevideo.com a device asks for - Google's servers and the caches are counted by name"
	if [ -f $SC_HIDDEN ] && [ -z "$was" ]; then zap_log "YouTube cache: the names of the provider's cache are not resolved any more (dnsmasq says there is no such name when the address is in $( tr '\n' ' ' < $SC_NETS )) - a player gives the cache up at once instead of waiting 1-4 s for every refused connection"
	elif [ ! -f $SC_HIDDEN ] && [ -n "$was" ]; then zap_log "YouTube cache: the names of the provider's cache are resolved again"; fi
	return 0
}

# On schema migration keep only unexpired addresses and their remaining TTL.
gvn_elems()
{
	nft list set inet "$GVN_T" "$1" 2>/dev/null | tr ',{}' '\n\n\n' |
	awk '$1~/^[0-9a-fA-F.:]+$/ && $1~/[.:]/ {
		for(i=2;i<NF;i++) if($i=="expires" && $(i+1)~/^[0-9][0-9dhms]*$/ && $(i+1)+0>0)
			printf "%s%s timeout %s", (n++ ? ", " : ""), $1, $(i+1)
	}'
}

gvn_table()
{
	local st nets e4 e6 skip
	st="$GVN_VER $( md5sum < $GVN_NETS 2>/dev/null | cut -c1-32 )"
	if nft list chain inet $GVN_T luci_gvmark >/dev/null 2>&1 && [ "$( cat $GVN_STAMP 2>/dev/null )" = "$st" ]; then return 0; fi
	nets=$( grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/[0-9]+$' $GVN_NETS 2>/dev/null | tr '\n' ',' | sed 's/,$//' )
	[ -n "$nets" ] || return 1
	# Updating network membership alone must not flush learned DNS sets.
	if [ "$(cut -d' ' -f1 "$GVN_STAMP" 2>/dev/null)" = "$GVN_VER" ] &&
		nft list chain inet "$GVN_T" luci_gvmark >/dev/null 2>&1 &&
		nft list set inet "$GVN_T" gvdns6 >/dev/null 2>&1 &&
		printf 'flush set inet %s goog4\nadd element inet %s goog4 { %s }\n' "$GVN_T" "$GVN_T" "$nets" | nft -f -; then
		echo "$st" > "$GVN_STAMP"
		return 0
	fi
	e4=$( gvn_elems gvdns4 )
	e6=$( gvn_elems gvdns6 )
	skip=$( gvn_elems gvskip4 )
	nft -f - <<EOF || return 1
table inet $GVN_T
delete table inet $GVN_T
table inet $GVN_T {
	set gvdns6 { type ipv6_addr; flags timeout; timeout 2h; size 2048; $( [ -n "$e6" ] && echo "elements = { $e6 }" ) }
	set gvdns4 { type ipv4_addr; flags timeout; timeout 2h; $( [ -n "$e4" ] && echo "elements = { $e4 }" ) }
	set gvskip4 { type ipv4_addr; flags timeout; timeout 2h; $( [ -n "$skip" ] && echo "elements = { $skip }" ) }
	set goog4 { type ipv4_addr; flags interval; auto-merge; elements = { $nets } }
	chain luci_gvmark {
		type filter hook forward priority mangle - 10; policy accept;
		ip daddr @gvdns4 ip daddr @goog4 ct mark set ct mark or $GV_G
		ip daddr @gvdns4 ip daddr != @goog4 ct mark set ct mark or $GV_C
	}
}
EOF
	echo "$st" > $GVN_STAMP
}

gvn_off()
{
	GVN_NF=; GVN_HIDE=
	gvn_dropin off
	nft delete table inet $GVN_T 2>/dev/null
	rm -f $GVN_STAMP $GVN_FEED
}

gvn_apply()
{
	sc_migrate
	GVN_NF=; GVN_HIDE=
	if ! sc_wanted || [ -f $GVN_REFUSED ] || [ -z "$( gvn_dirs )" ]; then gvn_off; return 0; fi
	sc_nets_ensure
	if command -v nft >/dev/null 2>&1 && gvn_nftset && gvn_table; then GVN_NF=1; else nft delete table inet $GVN_T 2>/dev/null; rm -f $GVN_STAMP $GVN_FEED; fi
	sc_gain_step
	sc_hide_wanted && sc_hide_can && GVN_HIDE=1
	if [ -z "$GVN_NF$GVN_HIDE" ]; then gvn_dropin off; return 0; fi
	if gvn_dropin on; then
		[ -n "$GVN_NF" ] && : > $GVN_FEED
	else
		nft delete table inet $GVN_T 2>/dev/null; rm -f $GVN_STAMP $GVN_FEED
	fi
	return 0
}

sc_hide_status()
{
	sc_wanted || return 0
	local m=$( sc_hide_mode )
	[ "$m" = auto ] && [ -s $SC_GAIN ] && echo "gain|$( cat $SC_GAIN )|$( sc_gain_now | tr ' ' '|' )"
	if [ "$m" = off ]; then echo "hide|off|off"
	elif c6_active; then echo "hide|via6|$m"
	elif [ -f $SC_HIDDEN ]; then echo "hide|on|$m"
	elif [ -f $GVN_REFUSED ]; then echo "hide|refused|$m"
	elif ! sc_hide_can; then echo "hide|cannot|$m"
	elif [ "$m" = auto ] && ! sc_hide_alt; then echo "hide|noalt|$m"
	elif [ "$m" = auto ] && sc_hide_pending; then echo "hide|pending|$m"
	elif [ "$m" = auto ] && ! sc_hide_gain; then echo "hide|$( [ "$( cut -d'|' -f1 $SC_GAIN 2>/dev/null )" = n ] && echo nogain || echo measure )|$m"
	elif ! sc_hide_wanted; then echo "hide|mixed|$m"
	else echo "hide|wait|$m"; fi
}

gvn_status()
{
	sc_wanted || return 0
	if gvn_ready; then
		echo "byname|on|$( nft list set inet $GVN_T gvdns4 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+' | sort -u | grep -c . )"
	elif ! gvn_nftset; then echo "byname|nonftset"
	elif [ -f $GVN_REFUSED ]; then echo "byname|refused"
	elif [ -z "$( gvn_dirs )" ]; then echo "byname|nodir"
	else echo "byname|wait"; fi
}

gvn_cleanup()
{
	local d c= h=
	for d in $( gvn_dirs ); do
		[ -f "$d/zapret2-luci-gvf.conf" ] && { rm -f "$d/zapret2-luci-gvf.conf"; c=1; }
	done
	[ -f $GVN_HOSTS ] && { rm -f $GVN_HOSTS; h=1; }
	if [ -s $PIN_LIST ] && awk -F'|' '{ print $1 }' $PIN_LIST | grep -qE "$PIN_YT"; then
		awk -F'|' -v R="$PIN_YT" '$1 !~ R' $PIN_LIST > $PIN_LIST.new && mv -f $PIN_LIST.new $PIN_LIST
		pin_apply >/dev/null 2>&1
	fi
	if [ -n "$c" ]; then gvn_restart
	elif [ -n "$h" ]; then
		if [ -n "$DIAG_GVN_CALLS" ]; then echo "dnsmasq hup" >> "$DIAG_GVN_CALLS"; else for d in $( pidof dnsmasq ); do kill -HUP "$d" 2>/dev/null; done; fi
	fi
	rm -f /etc/zapret2-luci/gvn.off /etc/zapret2-luci/gvn.conf /etc/zapret2-luci/gvfilt.on /etc/zapret2-luci/gvfilt.state \
		/tmp/zapret2.d/gvn.chains /tmp/zapret2.d/gvn.names /tmp/zapret2.d/gvn.dban /tmp/zapret2.d/gvf.* /tmp/zapret2-fastfail.syn /tmp/zapret2.d/fastfail.names \
		/etc/zapret2-luci/fastfail.wsoff
	gvn_apply >/dev/null 2>&1
	return 0
}

FF_CUTOFF=/etc/zapret2-luci/fastfail.cutoff
FF_RATE=/etc/zapret2-luci/fastfail.ratemode
ff_rate_mode() { if [ -f "$FF_RATE" ]; then cat "$FF_RATE"; else echo auto; fi; }
FF_STAT=/tmp/zapret2-fastfail.stat
FF_SRC=/usr/share/zapret2-luci
FF_LUA=/etc/zapret2-luci/lua/fastfail.lua
FF_PREV=/etc/zapret2-luci/fastfail.custom-was-off

ff_others()
{
	ls "$( dirname "$FF_CD" )" 2>/dev/null | grep -vxF "$( basename "$FF_CD" )" | tr '\n' ' ' | sed 's/ $//'
}

ff_why()
{
	local v acc zfo
	[ -x "$ZAPRET_BASE/nfq2/nfqws2" ] || { echo "zapret2 is not installed"; return; }
	[ "$( cfgv FWTYPE )" = iptables ] && { echo "the firewall type is iptables: the watcher needs nftables"; return; }
	command -v nft >/dev/null 2>&1 || { echo "no nftables on this system"; return; }
	v=$( "$ZAPRET_BASE/nfq2/nfqws2" --version 2>&1 | grep -oE 'v[0-9]+(\.[0-9]+)+' | head -n 1 )
	echo "${v#v}" | awk -F. '{ exit !($1 > 1 || ($1 == 1 && ($2 > 0 || $3 >= 5))) }' || { echo "zapret2 ${v:-of an unknown version} has no Lua timers (1.0.5 or newer is needed)"; return; }
	[ "$( uci -q get firewall.@defaults[0].flow_offloading )" = 1 ] && { echo "flow offloading is on in the firewall: the answers of working handshakes would go past the watcher"; return; }
	zfo=$( cfgv FLOWOFFLOAD )
	case "$zfo" in software|hardware) echo "zapret2 runs flow offloading (FLOWOFFLOAD=$zfo): the answers of working handshakes would go past the watcher"; return ;; esac
	acc=$( hw_accel ) && { echo "$acc is active: connections go past the firewall"; return; }
	[ -f "$FF_SRC/fastfail.lua" ] && [ -f "$FF_SRC/fastfail.custom" ] || { echo "the files of the watcher are not installed"; return; }
}

ff_nets()
{
	[ -s $YT_NODES ] || return 0
	mkdir -p "$( dirname $FF_NETS )"
	awk '{ split($2, a, "."); if (a[4] != "") n[a[1] "." a[2] "." a[3] ".0/24"] = 1 } END { for (k in n) print k }' $YT_NODES | sort > $FF_NETS.new
	if [ -s $FF_NETS.new ] && ! cmp -s $FF_NETS.new $FF_NETS; then mv -f $FF_NETS.new $FF_NETS; else rm -f $FF_NETS.new; fi
}

ff_restart()
{
	if pidof nfqws2 >/dev/null 2>&1; then "$EXE_DIR/safe-apply.sh" apply 0 restart; else "$EXE_DIR/safe-apply.sh" apply 0 sync; fi
}

ff_refresh()
{
	local p
	[ -f "$FF_CD" ] || { rm -f $FF_STALE; return 0; }
	if ! { cmp -s "$FF_SRC/fastfail.lua" $FF_LUA && cmp -s "$FF_SRC/fastfail.custom" "$FF_CD"; }; then
		mkdir -p "$( dirname $FF_LUA )" && cp -f "$FF_SRC/fastfail.lua" $FF_LUA && chmod 644 $FF_LUA &&
			cp -f "$FF_SRC/fastfail.custom" "$FF_CD" || { echo "ERROR: cannot update the files of the watcher"; return 1; }
		p=$( ff_pids )
		if [ -n "$p" ]; then echo "0|$p|0|" > $FF_STALE; else rm -f $FF_STALE; echo "the watcher's files updated (zapret2 does not run: nothing to restart)"; fi
	fi
	if [ ! -f $FF_STALE ] && ff_oldcode; then p=$( ff_pids ); [ -z "$p" ] || echo "0|$p|0|" > $FF_STALE; fi
	[ -f $FF_STALE ] || return 0
	ff_load
}

ff_oldcode() { [ -s $FF_STAT ] && awk 'NF < 7 { f = 1 } END { exit !f }' $FF_STAT; }

ff_pids() { ${DIAG_FF_PIDS:-pidof nfqws2} 2>/dev/null | tr ' ' '\n' | sort -n | tr '\n' ',' | sed 's/,$//'; }

ff_load()
{
	local n p t w now out rc why
	IFS='|' read -r n p t w < $FF_STALE
	case "$n" in ''|*[!0-9]*) n=0 ;; esac
	case "$t" in ''|*[!0-9]*) t=0 ;; esac
	if [ "$( ff_pids )" != "$p" ]; then
		rm -f $FF_STALE; ff_oldcode && rm -f $FF_STAT
		zap_log "quick end of cut handshakes: its updated files are in use (zapret2 was restarted meanwhile)"
		return 0
	fi
	now=$( pd_now )
	if [ $n -ge $FF_STALE_N ]; then [ $(( now - t )) -ge 3600 ] || return 1; else [ $n = 0 ] || [ $(( now - t )) -ge 50 ] || return 1; fi
	out=$( ff_restart 2>&1 ); rc=$?
	if [ $rc = 0 ]; then
		rm -f $FF_STALE; ff_oldcode && rm -f $FF_STAT
		zap_log "quick end of cut handshakes: its files were older than the package - updated, zapret2 restarted"
		echo "the watcher's files updated, zapret2 restarted"
		return 0
	fi
	why=$( printf '%s\n' "$out" | grep -m1 '^ERROR' | cut -c1-160 )
	why="rc $rc${why:+, $why}"
	n=$(( n + 1 ))
	echo "$n|$p|$now|$why" > $FF_STALE
	if [ "$why" != "$w" ] || [ $n = $FF_STALE_N ]; then
		zap_log "quick end of cut handshakes: its files were updated, zapret2 did not restart (try $n: $why); $( [ $n -ge $FF_STALE_N ] && echo "tried again once an hour" || echo "tried again in a minute" ) - until then the old code runs"
	fi
	echo "ERROR: the watcher's files updated, zapret2 did not restart ($why)"; return 1
}

FF_DEVSTAT=/tmp/zapret2-fastfail.dev
FF_BUILT=/tmp/zapret2.d/ff.built
FF_DT=zapret2_luci_ffdev
FF_BIT=0x00400000
FF_AUTO_N=${DIAG_FF_AUTO_N:-5}

ff_master() { case "$( pd_line $FF_MODES '*' | cut -d'|' -f2 )" in on|auto) echo on ;; *) echo off ;; esac; }

ff_migrate()
{
	[ -f $FF_MODES ] || { mkdir -p "$( dirname $FF_MODES )"; : > $FF_MODES; }
	rm -f $FF_DEVS
	return 0
}

ff_devcount()
{
	local ips
	ips=" $( pd_ips "$1" | tr '\n' ' ' ) "
	awk -v I="$ips" 'index(I, " " $1 " ") { w += $2; r += $4; t += $5; c += $6 } END { printf "%d %d %d %d\n", r, t, w, c }' $FF_DEVSTAT 2>/dev/null || echo "0 0 0 0"
}

ff_dev_apply()
{
	local nets m e r=
	ff_migrate
	if [ ! -f "$FF_CD" ]; then nft delete table inet $FF_DT 2>/dev/null; rm -f $FF_BUILT; return 0; fi
	nets=$( grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+(/[0-9]+)?$' $FF_NETS 2>/dev/null | tr '\n' ',' | sed 's/,$//' )
	[ -n "$nets" ] || { nft delete table inet $FF_DT 2>/dev/null; rm -f $FF_BUILT; return 0; }
	r=$( awk -F'|' '$1 != "*" && $2 == "off" { print $1 }' $FF_MODES | while read -r e; do
		m=$( pd_match "$e" ); [ -n "$m" ] || continue
		[ -n "$nets" ] && echo "		$m ip daddr { $nets } tcp dport 443 return"
	done )
	if [ "$( ff_master )" = on ]; then
		[ -n "$nets" ] && r="$r
		ip daddr { $nets } tcp dport 443 counter ct mark set ct mark or $FF_BIT comment \"*\""
	fi
	[ -n "$r" ] || r="ip daddr 0.0.0.0/32 counter"
	nft -f - <<-EOF || { echo "ERROR: the rules of the devices were not accepted"; return 1; }
	table inet $FF_DT
	delete table inet $FF_DT
	table inet $FF_DT {
		chain luci_ffdev {
			type filter hook forward priority filter - 2; policy accept;
	$r
		}
	}
	EOF
	pd_now > $FF_BUILT
	return 0
}

FF_TRY=/tmp/zapret2.d/ff.try
FF_HOLD=/etc/zapret2-luci/fastfail.hold

ff_held()
{
	[ -s $FF_HOLD ] && [ "$( pd_now )" -lt "$( cat $FF_HOLD )" ] 2>/dev/null
}
ff_tried()
{
	[ -s $FF_TRY ] && [ $(( $( pd_now ) - $( cat $FF_TRY ) )) -lt 86400 ] 2>/dev/null
}
FF_WHYC=/tmp/zapret2.d/ff.why
FF_PEND=/tmp/zapret2.d/ff.pend
FF_STALE=/tmp/zapret2.d/ff.stale
FF_STALE_N=5
FF_NIGHT=/tmp/zapret2.d/ff.night
FF_GRACE=1800
FF_RETEST=604800

ff_self() { [ ! -f $FF_BYHAND ]; }
ff_hand() { [ -f $FF_BYHAND ] || grep -qx "$1" $FF_HAND 2>/dev/null; }
ff_hour() { echo "${DIAG_TEST_HOUR:-$( date +%H )}"; }
ff_night() { [ "$( ff_hour )" = 04 ] && [ "$( cat $FF_NIGHT 2>/dev/null )" != "$(( $( pd_now ) / 86400 ))" ]; }
ff_may_restart()
{
	local c
	ff_self || return 0
	[ -n "$1" ] && ff_hand "$1" && return 0
	c=$( cat $FF_SELF 2>/dev/null )
	[ $(( $( pd_now ) - ${c:-0} )) -lt $FF_GRACE ] 2>/dev/null && return 0
	ff_night
}
ff_restarted() { ff_self && echo $(( $( pd_now ) / 86400 )) > $FF_NIGHT; return 0; }

ff_blind()
{
	[ -s $FF_STAT ] && awk '$5 + 0 >= 10 && $6 + 0 == 0 { f = 1 } END { exit !f }' $FF_STAT
}

ff_auto()
{
	local m now why
	m=$( ff_master ); now=$( pd_now )
	if [ -f "$FF_CD" ]; then
		[ "$m" = off ] && { do_fastfail off >/dev/null; echo "the watcher switched off (mode off)"; return 1; }
		ff_refresh
		if ff_blind && ff_may_restart; then
			ff_restarted
			mkdir -p "$( dirname $FF_HOLD )"; echo $(( now + 7 * 86400 )) > $FF_HOLD
			do_fastfail off >/dev/null
			zap_log "quick end of cut handshakes (automatic): blind - the answers of the servers go past the firewall; switched off for a week"
			echo "the watcher was blind: switched off for a week"
			return 1
		fi
		return 0
	fi
	[ "$m" = off ] && { echo "the watcher is off"; return 1; }
	ff_held && { echo "the watcher is held off until $( cat $FF_HOLD )"; return 1; }
	ff_tried && { echo "a start failed within the last day"; return 1; }
	at_running && { echo "a strategy selection runs"; return 1; }
	ff_nets
	[ -s $FF_NETS ] || { echo "no filtered video server known yet (the YouTube check finds them)"; return 1; }
	why=$( cat $FF_WHYC 2>/dev/null )
	if [ -z "$why" ] || [ $(( now - ${why%%|*} )) -ge 3600 ] 2>/dev/null; then
		why=$( ff_why )
		if [ -n "$why" ]; then echo "$now|$why" > $FF_WHYC; else rm -f $FF_WHYC; fi
	else
		why=${why#*|}
	fi
	[ -z "$why" ] || { echo "the watcher cannot run here: $why"; return 1; }
	ff_may_restart watcher || { echo "the watcher starts at night (04:00-05:00)"; return 1; }
	ff_restarted
	echo "$now" > $FF_TRY
	if do_fastfail on >/dev/null 2>&1; then
		rm -f $FF_TRY
		zap_log "quick end of cut handshakes (automatic): switched on for $( tr '\n' ' ' < $FF_NETS )"
		echo "the watcher switched on by itself"
	else
		zap_log "quick end of cut handshakes (automatic): could not be switched on, tried again in a day"
		echo "the watcher could not be switched on"
	fi
	return 1
}

FF_WINT=/tmp/zapret2-fastfail.win
FF_AB=/tmp/zapret2-fastfail.ab
FF_WST=/tmp/zapret2-fastfail.ws
FF_WSAB=/tmp/zapret2-fastfail.wsab
ff_line()
{
	local l
	[ -f "$1" ] && [ ! -L "$1" ] || return 1
	l=$( head -c 200 "$1" 2>/dev/null | head -n 1 | tr -cd 'a-z0-9 ' )
	echo "$l" | grep -qE '^[a-z0-9]+( [0-9]+){1,18}$' || return 1
	echo "$l"
}

ff_has_fixer()
{
	awk -F. 'NR == 1 { ok=($1>1 || ($1==1 && ($2>0 || $3+0>=9))) } END { exit !ok }' "$ZAPRET_BASE/.zapret2-version" 2>/dev/null
}

ff_method()
{
	case "$(cat "$FF_METHOD" 2>/dev/null)" in
		wssize|wssize_fixer|off) cat "$FF_METHOD" ;;
		*) echo auto ;;
	esac
}

ff_ws_keep()
{
	[ "$(ff_method)" = auto ] || return 0
	local v l
	l=$( ff_line $FF_WST ) || return 0
	[ "$l" = "$( cat $FF_WS 2>/dev/null )" ] && return 0
	mkdir -p "$( dirname $FF_WS )"; echo "$l" > $FF_WS
	set -- $( cat $FF_WS )
	case "$1" in on) v="kept on" ;; *) v="switched off: it did not help" ;; esac
	zap_log "small window with scaling: $v - answered with it $2 of $3, without it $4 of $5; in the first 8 s of a video connection $6 KB with it ($7), $8 KB without it ($9)"
	[ "$1" = on ] || [ ! -f "$FF_CD" ] || { if ff_hand win; then ff_restart >/dev/null 2>&1; else : > $FF_PEND; fi; }
	return 0
}

ff_offload_on()
{
	case "$( cfg_file_get_param "$ZAPRET_CONFIG" FLOWOFFLOAD 2>/dev/null )" in software|hardware) return 0 ;; esac
	[ "$( uci -q get firewall.@defaults[0].flow_offloading )" = 1 ]
}
ff_win_keep()
{
	local v l
	l=$( ff_line $FF_WINT ) || return 0
	[ "$l" = "$( cat $FF_WIN 2>/dev/null )" ] && return 0
	mkdir -p "$( dirname $FF_WIN )"; echo "$l" > $FF_WIN
	set -- $( cat $FF_WIN )
	case "$1" in on) v="kept on" ;; *) v="switched off: it did not help" ;; esac
	zap_log "quick end of cut handshakes: the small window $v - answered with it $2 of $3, without it $4 of $5"
}

ff_self_take()
{
	local d=
	ff_hand watcher || [ ! -f "$FF_CUTOFF" ] || { rm -f "$FF_CUTOFF"; d=1; }
	ff_hand win || [ -f $FF_WINON ] || { : > $FF_WINON; d=1; }
	ff_hand syn || [ -f $FF_SYNON ] || { : > $FF_SYNON; rm -f $FF_SYNST; d=1; }
	if ! ff_hand open && [ -f $SC_NOOPEN ]; then rm -f $SC_NOOPEN $SC_OPENV $SC_OPENW; sc_apply >/dev/null 2>&1; fi
	if ! ff_hand hide && [ "$( sc_hide_mode )" != auto ]; then echo auto > $SC_HIDE; rm -f $SC_ALT; gvn_apply >/dev/null 2>&1; fi
	ff_migrate
	ff_hand watcher || [ "$( ff_master )" = on ] || pd_setmode $FF_MODES others on >/dev/null
	[ -z "$d" ] || [ ! -f "$FF_CD" ] || : > $FF_PEND
	return 0
}

ff_self_first()
{
	ff_self || return 0
	[ -f $FF_SELF ] && return 0
	mkdir -p "$( dirname $FF_SELF )"; echo 0 > $FF_SELF
	ff_self_take
	zap_log "YouTube speed-up: automatic - the router switches its four functions by itself (a restart of zapret2 for that only between 04:00 and 05:00)"
}

ff_self_step()
{
	local at
	ff_self || { rm -f $FF_PEND; return 0; }
	if [ -f $FF_PEND ]; then
		ff_may_restart || return 0
		rm -f $FF_PEND; ff_restarted
		ff_restart >/dev/null 2>&1
		zap_log "YouTube speed-up (automatic): zapret2 restarted at night to apply what was decided"
		return 0
	fi
	# Refresh a saved comparison only in the automatic maintenance window.
	if [ "$(ff_method)" = auto ] && [ -f "$FF_CD" ] && [ -s "$FF_WS" ] &&
		ff_night && ! ff_offload_on; then
		at=$(date -r "$FF_WS" +%s 2>/dev/null) || return 0
		if [ $(( $(pd_now) - at )) -ge "$FF_RETEST" ] && [ -z "$(yt_busy)" ]; then
			mv "$FF_WS" "$FF_WS.previous" || return 0
			rm -f "$FF_WST" "$FF_WSAB"
			ff_restarted
			if ff_restart >/dev/null 2>&1; then rm -f "$FF_WS.previous"
			else mv "$FF_WS.previous" "$FF_WS"; fi
			return 0
		fi
	fi
	ff_hand win && return 0
	[ -s $FF_WIN ] && [ "$( cut -d' ' -f1 $FF_WIN )" = off ] || return 0
	at=$( date -r $FF_WIN +%s 2>/dev/null ) || return 0
	[ $(( $( pd_now ) - at )) -ge $FF_RETEST ] 2>/dev/null && ff_night || return 0
	ff_restarted
	do_fastfail wintest >/dev/null 2>&1
	zap_log "YouTube speed-up (automatic): the small window did not help a week ago - tested again (zapret2 restarted at night)"
	return 0
}

ff_tick()
{
	ff_migrate
	ff_self_first
	ff_auto || return 0
	ff_win_keep
	ff_ws_keep
	ff_self_step
	nft list chain inet $FF_DT luci_ffdev >/dev/null 2>&1 || { ff_dev_apply >/dev/null; echo "the marking table put back"; return 0; }
	echo "checked"
	return 0
}

PM_T=zapret2_luci_pairs
PM_SIG=/tmp/zapret2.d/pairs.sig

pm_nets()
{
	if [ -n "$DIAG_PM_NETS" ]; then echo "$DIAG_PM_NETS"; return; fi
	grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+(/[0-9]+)?$' $FF_NETS 2>/dev/null | tr '\n' ',' | sed 's/,$//'
}

pm_clean() { nft delete table inet $PM_T 2>/dev/null; rm -f $PM_SIG; return 0; }

pm_apply()
{
	local nets sig sigold
	command -v nft >/dev/null 2>&1 || return 0
	nets=$( pm_nets )
	[ -n "$nets" ] || { pm_clean; return 0; }
	sig=$( echo "1 $nets" | md5sum | cut -c1-12 )
	read -r _ sigold 2>/dev/null < $PM_SIG
	[ "$sigold" = "$sig" ] && nft list chain inet $PM_T luci_pmout >/dev/null 2>&1 && return 0
	nft -f - <<-EOF || return 1
	table inet $PM_T
	delete table inet $PM_T
	table inet $PM_T {
		set nets { type ipv4_addr; flags interval; elements = { $nets } }
		set syn { type inet_service . ipv4_addr; flags dynamic,timeout; timeout 1d; size 16384; }
		set ans { type inet_service . ipv4_addr; flags dynamic,timeout; timeout 1d; size 16384; }
		chain luci_pmout {
			type filter hook postrouting priority srcnat + 10; policy accept;
			ip daddr @nets tcp dport 443 tcp flags & (syn | ack) == syn update @syn { tcp sport . ip daddr counter }
		}
		chain luci_pmin {
			type filter hook prerouting priority raw - 10; policy accept;
			ip saddr @nets tcp sport 443 tcp flags & (syn | ack) == (syn | ack) update @ans { tcp dport . ip saddr counter }
		}
	}
	EOF
	echo "$( pd_now ) $sig" > $PM_SIG
}

pm_set()
{
	nft -n list set inet $PM_T $1 2>/dev/null | tr ',{}' '\n\n\n' | awk -v K=$1 '{
		port = ""; pk = 0
		for (i = 1; i <= NF; i++) {
			if ($i == "." && port == "") { port = $(i - 1); ip = $(i + 1) }
			if ($i == "packets") pk = $(i + 1)
		}
		if (port ~ /^[0-9]+$/) print K, port "." ip, pk + 0
	}'
}

pm_status()
{
	local since
	nft list chain inet $PM_T luci_pmout >/dev/null 2>&1 || return 0
	read -r since _ 2>/dev/null < $PM_SIG
	{ pm_set syn; pm_set ans; } | awk -v S="${since:-0}" '
		$1 == "syn" { s[$2] = $3 }
		$1 == "ans" { a[$2] = $3 }
		END {
			for (k in s) {
				n++; sy += s[k]
				if (!(k in a) || a[k] + 0 == 0) { dead++; sd += s[k] }
				else if (s[k] >= a[k] + 2) mixed++
				else good++
			}
			printf "pairs|%d|%d|%d|%d|%d|%d|%d\n", S, n, good, dead, mixed, sy, sd
		}'
}

pm_note()
{
	[ -s $FF_STAT ] && awk '$7 == 1 { printf "; cut handshakes: %d ended and no repeat got an answer (switched itself off)", $3 }' $FF_STAT
	[ -s $FF_SYNST ] && awk '{ printf "; silent SYNs refused: %d, data came after one %d times%s", $1, $2, ($3 == 1 ? " (switched itself off)" : "") }' $FF_SYNST
	pm_status | awk -F'|' '$3 > 0 { printf "; pairs (source port, server) to the filtered servers: %d seen, %d answered, %d never answered (%d of %d SYNs), %d mixed", $3, $4, $5, $8, $7, $6 }'
}

do_pairs()
{
	case "$1" in
		clean) pm_clean ;;
		status) pm_apply; pm_status ;;
		list) { pm_set syn; pm_set ans; } | sort -k2,2 -k1,1r ;;
		*) echo "usage: diag.sh pairs status|list|clean"; return 2 ;;
	esac
}

TICK=/tmp/zapret2.d/tick
TICK_ST=$TICK.st
TICK_HUNG=${DIAG_TICK_HUNG:-300}
TICK_STALE=${DIAG_TICK_STALE:-300}

tick_step()
{
	local name=$1
	shift
	echo "$name" > $TICK.cur
	"$@" > $TICK.out 2>&1
	cat $TICK.out
	echo "$name|$( tail -n 1 $TICK.out )" >> $TICK.new
}

tick_note() { sed -n "s/^$1|//p" $TICK.new 2>/dev/null | head -n 1; }

do_tick()
{
	local p t now last took runs slow h ws sigold
	now=$( pd_now )
	if read -r p t 2>/dev/null < $TICK.pid && [ -n "$p" ] && kill -0 "$p" 2>/dev/null && grep -q 'diag.sh' /proc/$p/cmdline 2>/dev/null; then
		[ $(( now - ${t:-0} )) -lt $TICK_HUNG ] && return 0
		pkill -9 -P "$p" 2>/dev/null; kill -9 "$p" 2>/dev/null
		zap_log "the minute step hung at '$( cat $TICK.cur 2>/dev/null )' for $(( (now - t) / 60 )) min - ended"
	fi
	echo "$$ $now" > $TICK.pid
	last=$( sed -n '1s/^last|\([0-9]*\).*/\1/p' $TICK_ST 2>/dev/null )
	[ -n "$last" ] && [ $(( now - last )) -ge $TICK_STALE ] && zap_log "the minute step did not run for $(( (now - last) / 60 )) min"
	: > $TICK.new
	c6_apply >/dev/null 2>&1
	gvn_apply >/dev/null 2>&1
	pm_apply >/dev/null 2>&1
	load_sample
	device_record
	if [ "$(ff_rate_mode)" != off ] && ! grep -q reduced "$YT_RAM.load"; then
		"$EXE_DIR/diag.sh" _ytsample </dev/null >/dev/null 2>&1 &
	fi
	tick_step cache sc_tick
	tick_step watcher ff_tick
	tick_step pins pin_tick
	tick_step ytcheck yt_auto_tick
	[ -x "$EXE_DIR/tg.sh" ] && tick_step telegram "$EXE_DIR/tg.sh" tick
	took=$(( $( pd_now ) - now ))
	read -r runs slow h 2>/dev/null < $TICK.hour
	case "$runs$slow$h" in ''|*[!0-9]*) runs=0; slow=0; h=$now ;; esac
	runs=$(( runs + 1 )); [ $took -gt $slow ] && slow=$took
	if [ $(( now - h )) -ge 3600 ]; then
		ws=; [ -s $FF_WSAB ] && ws="; window scaling: $( cat $FF_WSAB )"
		zap_log "minute step: $runs runs in the last hour, the longest $slow s; cache: $( tick_note cache ); watcher: $( tick_note watcher )$ws$( pm_note )"
		at_running || { find /tmp/zapret2.d -maxdepth 1 -name 'bclist.*' -mmin +120 -exec rm -f {} + 2>/dev/null; find /tmp/zapret2.d/autotune /tmp/zapret2.d/lab -type f ! -name stage -mmin +120 -exec rm -f {} + 2>/dev/null; }
		runs=0; slow=0; h=$now
	fi
	echo "$runs $slow $h" > $TICK.hour
	{ echo "last|$now|$took"; cat $TICK.new; } > $TICK.tmp && mv -f $TICK.tmp $TICK_ST
	rm -f $TICK.pid $TICK.cur $TICK.new $TICK.out $TICK.since
	return 0
}

tick_watchdog()
{
	local now last w line crond age=
	sc_cron_wanted || { rm -f $TICK.since; return 0; }
	now=$( pd_now )
	line=no; grep -q "$SC_MARKER" $CRONTAB_FILE 2>/dev/null && line=yes
	crond=no; pidof crond >/dev/null 2>&1 && crond=yes
	last=$( sed -n '1s/^last|\([0-9]*\).*/\1/p' $TICK_ST 2>/dev/null )
	[ -n "$last" ] || last=$( cat $TICK.since 2>/dev/null )
	case "$last" in ''|*[!0-9]*) echo "$now" > $TICK.since; last=$now ;; esac
	[ $(( now - last )) -ge $TICK_STALE ] && age=$(( (now - last) / 60 ))
	[ -n "$age" ] || [ $line = no ] || [ $crond = no ] || return 0
	w=$( cat $TICK.warned 2>/dev/null )
	case "$w" in ''|*[!0-9]*) w=0 ;; esac
	[ $(( now - w )) -ge 3600 ] || return 0
	echo "$now" > $TICK.warned
	zap_log "the minute step ${age:+has not run for $age min, }its cron line: $line, crond running: $crond - the task is put back"
	apply_cron_task_skipcache
	[ $crond = yes ] || { /etc/init.d/cron enable >/dev/null 2>&1; /etc/init.d/cron start >/dev/null 2>&1; }
	return 0
}

tick_status()
{
	local last took
	sc_cron_wanted || return 0
	IFS='|' read -r _ last took 2>/dev/null < $TICK_ST
	case "$last" in ''|*[!0-9]*) last=$( cat $TICK.since 2>/dev/null ); took=- ;; esac
	case "$last" in ''|*[!0-9]*) return 0 ;; esac
	echo "tick|$last|${took:--}|$(( $( pd_now ) - last ))"
}

do_fastfail()
{
	local why d own
	case "$1" in
		mode)
			case "$3" in on|off|default) ;; *) echo "usage: diag.sh fastfail mode <entry|others> on|off|default"; return 2 ;; esac
			[ "$2" != others ] && [ "$3" = on ] && { echo "usage: diag.sh fastfail mode <entry> off|default"; return 2; }
			[ "$2" = others ] && [ "$3" = default ] && set -- "$1" "$2" off
			ff_migrate
			pd_setmode $FF_MODES "$2" "$3" || return $?
			ff_dev_apply || return 1
			echo "done"
			;;
		refresh)
			ff_refresh; return $?
			;;
		rate)
			case "$2" in auto|on|off) ;; *) return 2 ;; esac
			local old_rate
			old_rate=$(ff_rate_mode)
			[ "$old_rate" != "$2" ] || return 0
			mkdir -p "$(dirname "$FF_RATE")" || return 1
			if [ "$2" = auto ]; then rm -f "$FF_RATE"
			else echo "$2" > "$FF_RATE.new" && mv "$FF_RATE.new" "$FF_RATE" || return 1; fi
			if [ -f "$FF_CD" ] && ! ff_restart; then
				if [ "$old_rate" = auto ]; then rm -f "$FF_RATE"; else echo "$old_rate" > "$FF_RATE"; fi
				return 1
			fi
			rm -f /tmp/zapret2-fastfail.rate "$YT_RAM.latest" "$YT_RAM.flows" "$YT_RAM.retry" "$YT_RAM.trials"
			nft flush set inet "$SC_T" scslow 2>/dev/null || :
			;;
		method)
			case "$2" in auto|wssize|wssize_fixer|off) ;; *) return 2 ;; esac
			[ "$2" = auto ] || [ "$2" = off ] || ff_has_fixer || { echo "ERROR: zapret2 1.0.9+"; return 2; }
			local old_method
			old_method=$(ff_method)
			[ "$old_method" = "$2" ] && return 0
			mkdir -p "$(dirname "$FF_METHOD")" || return 1
			echo "$2" > "$FF_METHOD.new" && mv "$FF_METHOD.new" "$FF_METHOD" || return 1
			rm -f "$FF_WST" "$FF_WSAB"
			if [ -f "$FF_CD" ] && ! ff_restart; then
				echo "$old_method" > "$FF_METHOD"
				return 1
			fi
			[ "$2" != auto ] || rm -f "$FF_METHOD"
			;;
		wintest)
			rm -f $FF_WIN $FF_WINT $FF_AB
			if [ -f "$FF_CD" ]; then ff_restart || return 1; echo "the small window is tested again (zapret2 restarted)"
			else echo "the small window is tested again when the watcher runs"; fi
			;;
		syn)
			case "$2" in
				on)  mkdir -p "$( dirname $FF_SYNON )"; : > $FF_SYNON ;;
				off) rm -f $FF_SYNON ;;
				*)   echo "usage: diag.sh fastfail syn on|off"; return 2 ;;
			esac
			rm -f $FF_SYNST
			if [ -f "$FF_CD" ]; then ff_restart || return 1; echo "the quick end of a silent connection: $2 (zapret2 restarted)"
			else echo "the quick end of a silent connection: $2"; fi
			;;
		win)
			case "$2" in
				on)  mkdir -p "$( dirname $FF_WINON )"; : > $FF_WINON ;;
				off) rm -f $FF_WINON ;;
				*)   echo "usage: diag.sh fastfail win on|off"; return 2 ;;
			esac
			if [ -f "$FF_CD" ]; then ff_restart || return 1; echo "the small window: $2 (zapret2 restarted)"
			else echo "the small window: $2"; fi
			;;
		self)
			case "$2" in
				on)
					rm -f $FF_BYHAND $FF_HAND $FF_TRY $FF_HOLD $FF_WHYC $FF_PEND $FF_NIGHT
					mkdir -p "$( dirname $FF_SELF )"; pd_now > $FF_SELF
					if [ -f "$FF_METHOD" ] || [ -f "$FF_RATE" ]; then rm -f "$FF_METHOD" "$FF_RATE"; [ ! -f "$FF_CD" ] || : > "$FF_PEND"; fi
					ff_self_take
					if [ -f $FF_PEND ]; then rm -f $FF_PEND; ff_restart || return 1; fi
					if [ -f "$FF_CD" ]; then ff_dev_apply >/dev/null; else ff_auto >/dev/null 2>&1; fi
					apply_cron_task_skipcache
					echo "the YouTube speed-up: automatic"
					;;
				off)
					mkdir -p "$( dirname $FF_BYHAND )"; : > $FF_BYHAND
					rm -f $FF_SELF $FF_PEND $FF_NIGHT
					echo "the YouTube speed-up: by hand"
					;;
				*) echo "usage: diag.sh fastfail self on|off"; return 2 ;;
			esac
			;;
		item)
			case "$2" in open|watcher|win|syn|hide) ;; *) set -- item ;; esac
			case "$3" in auto|on|off) ;; *) echo "usage: diag.sh fastfail item open|watcher|win|syn|hide auto|on|off"; return 2 ;; esac
			mkdir -p "$( dirname $FF_HAND )"
			if ! ff_self; then
				{ echo open; echo watcher; echo win; echo syn; [ "$( sc_hide_mode )" = auto ] || echo hide; } > $FF_HAND
				rm -f $FF_BYHAND $FF_PEND $FF_NIGHT
				pd_now > $FF_SELF
				apply_cron_task_skipcache
			fi
			{ grep -vx "$2" $FF_HAND 2>/dev/null; [ "$3" = auto ] || echo "$2"; } > $FF_HAND.new
			if [ -s $FF_HAND.new ]; then mv -f $FF_HAND.new $FF_HAND; else rm -f $FF_HAND.new $FF_HAND; fi
			if [ "$3" = auto ]; then
				pd_now > $FF_SELF
				ff_self_take
				if [ -f $FF_PEND ]; then rm -f $FF_PEND; ff_restart || return 1; fi
				[ "$2" = watcher ] && [ ! -f "$FF_CD" ] && ff_auto >/dev/null 2>&1
				zap_log "YouTube speed-up: $2 automatic again"
				echo "$2: automatic"
				return 0
			fi
			zap_log "YouTube speed-up: $2 by hand ($3), the others stay automatic"
			case "$2" in
				open)    do_skipcache open "$3" ;;
				hide)    do_skipcache hide "$3" ;;
				watcher)
					if [ "$3" = off ]; then : > "$FF_CUTOFF"; else rm -f "$FF_CUTOFF"; fi
					if [ -f "$FF_CD" ]; then ff_restart
					elif [ "$3" = on ]; then do_fastfail master on; fi ;;
				*)       do_fastfail "$2" "$3" ;;
			esac
			;;
		master)
			case "$2" in on|off) ;; *) echo "usage: diag.sh fastfail master on|off"; return 2 ;; esac
			ff_migrate
			pd_setmode $FF_MODES others "$2" || return $?
			rm -f $FF_TRY $FF_HOLD $FF_WHYC
			case "$2" in
				off) if [ -f "$FF_CD" ]; then do_fastfail off >/dev/null || return 1; fi ;;
				on)  if [ ! -f "$FF_CD" ]; then do_fastfail on || return $?; fi ;;
			esac
			[ -f "$FF_CD" ] && ff_dev_apply >/dev/null
			apply_cron_task_skipcache
			echo "the watcher: $2"
			;;
		devapply)
			ff_dev_apply
			tick_watchdog
			;;
		on)
			why=$( ff_why )
			[ -z "$why" ] || { echo "ERROR: $why"; return 3; }
			ff_nets
			[ -s $FF_NETS ] || { echo "ERROR: no filtered video server is known yet: run the YouTube check first"; return 3; }
			d=$( dirname $FF_LUA )
			mkdir -p "$d" && cp -f "$FF_SRC/fastfail.lua" $FF_LUA || { echo "ERROR: cannot write $FF_LUA"; return 1; }
			chmod 644 $FF_LUA; chmod 755 "$d"; chmod go+x /etc/zapret2-luci
			mkdir -p "$( dirname "$FF_CD" )" && cp -f "$FF_SRC/fastfail.custom" "$FF_CD" || { echo "ERROR: cannot write $FF_CD"; return 1; }
			rm -f $FF_STAT
			if [ "$( uci -q get $ZAPRET_CFG_SEC.DISABLE_CUSTOM )" = 1 ]; then
				d=$( ff_others )
				if [ -n "$d" ]; then
					rm -f "$FF_CD" $FF_LUA
					echo "ERROR: custom.d scripts are switched off in the settings, and the watcher is one of them: switching it on would also start $d. Remove those scripts or switch them on yourself (Settings - custom.d) first"
					return 3
				fi
				echo 1 > $FF_PREV
				uci set $ZAPRET_CFG_SEC.DISABLE_CUSTOM=0
				uci commit $ZAPRET_CFG_NAME
			fi
			ff_restart || { rm -f "$FF_CD"; nft delete chain inet ${ZAPRET_NFT_TABLE:-zapret2} luci_ff 2>/dev/null; ff_restart; echo "ERROR: zapret2 did not start with the watcher: it is removed again"; return 1; }
			apply_cron_task_skipcache
			echo "the watcher is on for $( tr '\n' ' ' < $FF_NETS )"
			;;
		off)
			[ -f "$FF_CD" ] || { echo "the watcher is off"; return 0; }
			rm -f "$FF_CD" $FF_LUA $FF_STAT
			if [ -f $FF_PREV ]; then
				uci set $ZAPRET_CFG_SEC.DISABLE_CUSTOM=1
				uci commit $ZAPRET_CFG_NAME
				rm -f $FF_PREV
			fi
			nft delete chain inet ${ZAPRET_NFT_TABLE:-zapret2} luci_ff 2>/dev/null
			ff_restart || return 1
			nft delete chain inet ${ZAPRET_NFT_TABLE:-zapret2} luci_ff 2>/dev/null
			nft delete table inet $FF_DT 2>/dev/null
			apply_cron_task_skipcache
			echo "the watcher is off"
			;;
		status)
			if [ -f "$FF_CD" ]; then echo "ff|on"; else echo "ff|off"; fi
			d=$( ff_others ); [ -n "$d" ] && echo "others|$d|$( [ "$( uci -q get $ZAPRET_CFG_SEC.DISABLE_CUSTOM )" = 1 ] && echo off || echo on )"
			[ -s $FF_NETS ] && echo "nets|$( tr '\n' ',' < $FF_NETS | sed 's/,$//' )"
			pm_status
			ff_migrate
			pd_status $FF_MODES | sed "1s/.*/default|$( ff_master )/"
			pd_devices $FF_MODES | while read -r d; do echo "fdev|$d|$( ff_devcount "$d" | tr ' ' '|' )"; done
			nft list table inet $FF_DT 2>/dev/null | awk '/counter packets/ && /comment "/ { p = 0
				for (i = 1; i <= NF; i++) if ($i == "packets") p = $(i + 1)
				c = $0; sub(/.*comment "/, "", c); sub(/".*/, "", c); printf "fcnt|%s|%d\n", c, p }'
			[ -s $YT_NODES ] && echo "found|$( awk '{ printf "%s%s", (NR > 1 ? "," : ""), $1 }' $YT_NODES )"
			[ -s $FF_STAT ] && echo "stat|$( tr ' ' '|' < $FF_STAT )"
			if [ -s $FF_WIN ]; then set -- $( cat $FF_WIN ); echo "win|$1|$2|$3|$4|$5"
			elif l=$( ff_line $FF_AB ) && set -- $l && [ $# -ge 5 ]; then echo "win|test|$2|$(( $2 + $3 ))|$4|$(( $4 + $5 ))"
			else echo "win|test|0|0|0|0"; fi
			echo "method|$(ff_method)"
			ff_has_fixer || echo "legacy|1"
			if grep -q reduced "$YT_RAM.load" 2>/dev/null; then echo 'monitor|reduced'
			elif [ "$(cat /proc/sys/net/netfilter/nf_conntrack_acct 2>/dev/null)" != 1 ]; then echo 'monitor|unavailable'
			else echo 'monitor|ready'; fi
			echo "rate|$(ff_rate_mode)"
			if [ -f "$FF_CUTOFF" ]; then echo "cut|off"; else echo "cut|on"; fi
			if [ -f $FF_WINON ]; then echo "winsw|on"; else echo "winsw|off"; fi
			if [ -f $FF_SYNON ]; then echo "synsw|on"; else echo "synsw|off"; fi
			[ -s $FF_SYNST ] && echo "syn|$( head -n 1 $FF_SYNST | tr " " "|" )"
			if [ -s $FF_WS ]; then echo "ws|$( tr ' ' '|' < $FF_WS )"
			elif [ -s $FF_WSAB ]; then echo "ws|$( tr ' ' '|' < $FF_WSAB )"; fi
			if ff_offload_on; then echo "wssw|offload"; else echo "wssw|on"; fi
			if ff_self; then echo "self|on|$( [ -f $FF_PEND ] && echo pend )|$( [ -f "$FF_CD" ] || ff_may_restart || echo night )$( [ -s $FF_HAND ] && printf '|%s' "$( tr '\n' ',' < $FF_HAND | sed 's/,$//' )" )"; else echo "self|off"; fi
			ff_held && echo "hold|$( cat $FF_HOLD )"
			ff_tried && echo "try|$( cat $FF_TRY )"
			ff_blind && echo "blind|1"
			[ -s $FF_STALE ] && echo "stale|$( cat $FF_STALE )"
			why=$( ff_why ); [ -n "$why" ] && echo "why|$why"
			;;
		*)
			echo "usage: diag.sh fastfail status|on|off|master on|off|self on|off|mode <entry|others> <mode>|refresh|wintest|win on|off|syn on|off"; return 2 ;;
	esac
	return 0
}

SC_NETS=/etc/zapret2-luci/skipcache.nets
SC_GNETS=/etc/zapret2-luci/skipcache.gnets
SC_BUILT=/tmp/zapret2.d/sc.built
SC_DISC=/tmp/zapret2.d/sc.disc
SC_T=zapret2_luci_skipcache
SC_AUTO_N=${DIAG_SC_AUTO_N:-6}
SC_TESTING="testing: the cache is refused, watching whether it moves to Google's servers"

sc_now() { pd_now; }

sc_net24() { for a in "$@"; do echo "$a"; done | awk -F. 'NF == 4 && $4 ~ /^[0-9]+$/ { print $1 "." $2 "." $3 ".0/24" }' | sort -u; }

sc_gnets_add()
{
	[ $# -gt 0 ] || return 0
	mkdir -p "$( dirname $SC_GNETS )"
	{ cat $SC_GNETS 2>/dev/null; sc_net24 "$@"; } | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.0/24$' | sort -u > $SC_GNETS.new && mv -f $SC_GNETS.new $SC_GNETS
}

sc_nets_ensure()
{
	if [ -s $YT_ISP ]; then
		mkdir -p "$( dirname $SC_NETS )"
		{ cat $SC_NETS 2>/dev/null; sc_net24 $( awk '{ print $2 }' $YT_ISP ); } | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+(/[0-9]+)?$' | sort -u > $SC_NETS.new && mv -f $SC_NETS.new $SC_NETS
	fi
	[ -s $YT_NODES ] && [ ! -s $SC_GNETS ] && sc_gnets_add $( awk '{ print $2 }' $YT_NODES )
	[ -s $SC_NETS ]
}

sc_discover()
{
	local c d ip
	: > "$WORK/sc.disc"
	yt_servers $( yt_clusters ) | while read -r d ip; do
		if yt_isp "$d"; then echo "$d $ip" >> "$WORK/sc.disc"; else sc_gnets_add "$ip"; fi
	done
	[ -s "$WORK/sc.disc" ] && { cat "$WORK/sc.disc" $YT_ISP 2>/dev/null | awk '!s[$1]++' > $YT_ISP.new && mv -f $YT_ISP.new $YT_ISP; }
	return 0
}

sc_migrate()
{
	local e
	[ -f $SC_MODES ] && return 0
	mkdir -p "$( dirname $SC_MODES )"
	if [ -s $SC_DEVS ] && [ -s $SC_NETS ]; then
		while read -r e; do echo "$e|on|on|$( sc_now )||"; done < $SC_DEVS > $SC_MODES
		echo "*|off|off|$( sc_now )||" >> $SC_MODES
	elif [ -s $SC_NETS ] && nft list table inet $SC_T >/dev/null 2>&1; then
		echo "*|on|on|$( sc_now )||" > $SC_MODES
	else
		: > $SC_MODES
	fi
	rm -f $SC_DEVS
	return 0
}

sc_wanted() { [ "$( pd_others $SC_MODES )" != off ] || grep -qE '^[^*][^|]*\|(on|auto)\|' $SC_MODES 2>/dev/null; }

# Only an automatic cache policy may grant a temporary retry. Explicit
# device rules take precedence, including a manual refusal under Auto.
sc_rate_rule()
{
	[ -n "$gv" ] && [ "$(pd_mode "$SC_MODES" "$1")" = auto ] || return 0
	echo "		$2 ip saddr @scslow ip daddr @cache tcp dport 443 counter accept"
	echo "		$2 ip saddr @scslow ct mark and $GV_C != 0 tcp dport 443 counter accept"
}

sc_rates()
{
	[ "$(ff_rate_mode)" != off ] || return 0
	{ [ ! -f "$FF_CD" ] || cat /tmp/zapret2-fastfail.rate 2>/dev/null
	  awk '$5=="tcp" && $6==1 {print $1,$2,$3,$4}' "$YT_RAM.latest" 2>/dev/null
	} |
	awk -v now="$(pd_now)" '
		function ip(s, a,i) {
			if(split(s,a,".")!=4) return 0
			for(i=1;i<=4;i++) if(a[i]!~/^[0-9]+$/ || length(a[i])>3 || a[i]+0>255) return 0
			return 1
		}
		NR<=48 && NF==4 && $1~/^[0-9]+$/ && now>=$1 && now-$1<90 &&
		ip($2) && ip($3) && $4~/^[0-9]+$/ && $4>=250000 && $4<=625000 && !seen[$2]++ {print $1,$2,$3,$4}
	'
}

# Resolve explicit device policy once per candidate. nft enforces it again on each SYN.
sc_trial_allowed()
{
	local key mac
	if [ -n "$DIAG_SC_HOSTIPS" ]; then
		mac=$(awk -v ip="$1" '$2==ip {print tolower($1); exit}' "$DIAG_SC_HOSTIPS")
	else
		mac=$(awk -v ip="$1" '$1==ip {print tolower($4); exit}' /proc/net/arp 2>/dev/null)
	fi
	key=$(awk -F'|' -v ip="$1" -v mac="$mac" '$1==ip || (mac!="" && tolower($1)==mac) {print $1; exit}' "$SC_MODES" 2>/dev/null)
	[ "$(pd_mode "$SC_MODES" "${key:-$1}")" = auto ] &&
		[ "$(pd_state "$SC_MODES" "${key:-$1}")" = on ]
}

# Use only a newly observed, direct cache transfer as the after sample.
# Keep the client on cooldown if no comparable transfer was observed.
sc_rate_tick()
(
	umask 077
	local at client server rate now action after deadline started via
	[ ! -f "$SC_HIDDEN" ] && [ "$(ff_rate_mode)" != off ] || return 0
	now=$(pd_now)
	: > "$WORK/trials"
	: > "$WORK/retry"
	[ ! -s "$YT_RAM.retry" ] || awk -v t="$now" -v report="$WORK/trials" -v flows="$YT_RAM.flows" '
		BEGIN {
			while ((getline row < flows)>0) {
				split(row,f," ")
				if(f[5]!="tcp" || f[7]!="cache" || f[1]>t) continue
				k=f[2] SUBSEP f[3] SUBSEP f[4]
				if(!(k in seen) || seen[k]>f[10]) seen[k]=f[10]
				if(f[11]>=3 && !(k in speed)) {speed[k]=f[6]; endtime[k]=f[1]}
			}
			close(flows)
		}
		NF==7 && $2<=t && t<$6 {
			if($5=="pending" && t>=$2+120) {
				sum=n=0
				for(k in speed) {
					split(k,a,SUBSEP)
					if(a[1]==$1 && seen[k]>$2 && endtime[k]<=$2+120) {sum+=speed[k];n++}
				}
				after=n?int(sum/n):0
				$5=!n?"unmeasured":(after>=$4*1.25?"improved":"ineffective")
				$6=t+($5=="ineffective"?1800:300)
				print t,$1,$3,$4,after,$5,$6,$7 > report
			}
			print
		}' "$YT_RAM.retry" > "$WORK/retry" || return 1
	# A relay is relevant only when this client has actually received data.
	if c6_active && [ -s "$C6_STAT.clients" ]; then
		awk -v t="$now" 'NF==3 && $2<=t && t-$2<15 && $3>0 {print $1}' "$C6_STAT.clients" > "$WORK/active"
	else : > "$WORK/active"; fi
	sc_rates > "$WORK/hints"
	while read -r at client server rate; do
		grep -q "^$(pd_re "$client") " "$WORK/retry" && continue
		[ "$(wc -l < "$WORK/retry")" -lt 64 ] || break
		sc_trial_allowed "$client" || continue
		via=idle
		if grep -Fxq "$client" "$WORK/active"; then
			via=delivering
			# Preserve a working relay unless that relay itself is slow.
			awk -v ip="$client" -v t="$now" '$2==ip && $7=="relay" && $8==1 && t>=$1 && t-$1<90 {ok=1} END{exit !ok}' "$YT_RAM.flows" 2>/dev/null || continue
		fi
		nft add element inet "$SC_T" scslow "{ $client timeout 2m }" >/dev/null 2>&1 || continue
		echo "$client $now $server $rate pending $((now+300)) $via" >> "$WORK/retry"
		echo "$now $client $server $rate 0 pending $((now+120)) $via" >> "$WORK/trials"
	done < "$WORK/hints"
	mv "$WORK/retry" "$YT_RAM.retry"
	if [ -s "$WORK/trials" ]; then
		while read -r started client server rate after action deadline via; do
			zap_log "YouTube: cache trial $action for $client, relay $via, before $rate B/s, after $after B/s (0 if unavailable)"
		done < "$WORK/trials"
		{ cat "$WORK/trials"; cat "$YT_RAM.trials" 2>/dev/null; } |
			awk -v t="$now" 'NF==8 && $1<=t && t-$1<3600 && ++n<=64' > "$WORK/history.trials"
		mv "$WORK/history.trials" "$YT_RAM.trials"
	fi
)

yt_log()
{
	local now
	now=$(pd_now)
	echo "monitor|$(ff_rate_mode)|$(cat /proc/sys/net/netfilter/nf_conntrack_acct 2>/dev/null || echo unknown)"
	[ ! -s "$YT_RAM.trials" ] || awk -v t="$now" 'NF==8 && $1<=t && t-$1<3600 {print "trial|" $1 "|" $2 "|" $3 "|" $4 "|" $5 "|" $6 "|" $7 "|" $8}' "$YT_RAM.trials"
	[ ! -s "$YT_RAM.flows" ] || awk -v t="$now" 'NF==11 && $1<=t && t-$1<3600 {print "flow|" $1 "|" $2 "|" $3 "|" $4 "|" $5 "|" $6 "|" $7 "|" $8 "|" $9 "|" $11}' "$YT_RAM.flows"
	return 0
}

# Keep static addresses and chains in the fingerprint. Ignore counters
# and learned elements so traffic alone cannot force a rebuild.
sc_live_sig()
{
	nft -s list table inet "$SC_T" > "$WORK/sc.live" 2>/dev/null || return 1
	grep -q 'chain luci_screfuse' "$WORK/sc.live" || return 1
	awk '$1=="set" {dynamic=($2~/^(gact|sca|scb|scopen|scslow)$/)}
		dynamic && $1=="size" {sub(/[[:space:]]*# count.*/,"")}
		dynamic && $1=="elements" {skip=1}
		skip {if(index($0,"}")) skip=0; next}
		{print}' "$WORK/sc.live" | md5sum | cut -c1-32
}

sc_apply()
{
	local spec live
	local nets gnets e m r c devs gv n6 m6 k6 so o1 o2 o3 x6 soe sod
	sc_migrate
	if ! sc_wanted; then
		nft delete table inet $SC_T 2>/dev/null
		rm -f $SC_BUILT
		return 0
	fi
	command -v nft >/dev/null 2>&1 || { echo "ERROR: no nftables on this system"; return 3; }
	if ! sc_nets_ensure; then
		nft delete table inet $SC_T 2>/dev/null
		rm -f $SC_BUILT
		return 0
	fi
	nets=$( tr '\n' ',' < $SC_NETS | sed 's/,$//' )
	gnets=$( cat $SC_GNETS 2>/dev/null | tr '\n' ',' | sed 's/,$//' )
	devs=$( pd_devices $SC_MODES )
	gv=; gvn_ready && gv=1
	so=; [ -n "$gv" ] && [ ! -f $SC_NOOPEN ] && so=1
	c=$( echo "$devs" | while read -r e; do
		m=$( pd_match "$e" ); [ -n "$m" ] || continue
		echo "		$m ip daddr @cache tcp dport 443 ct state new counter comment \"$e|cn\""
		echo "		$m ip daddr @cache udp dport 443 ct state new counter comment \"$e|qn\""
		echo "		$m ip daddr @cache meta l4proto { tcp, udp } th dport 443 ct original packets 10 counter comment \"$e|cd\""
		echo "		$m ip daddr @google meta l4proto { tcp, udp } th dport 443 ct state new counter comment \"$e|gn\""
		echo "		$m ip daddr @google meta l4proto { tcp, udp } th dport 443 ct original packets 10 counter comment \"$e|gd\""
		if [ -n "$gv" ]; then
			echo "		$m ct mark and $GV_C != 0 ip daddr != @cache tcp dport 443 ct state new counter comment \"$e|cn\""
			echo "		$m ct mark and $GV_C != 0 ip daddr != @cache udp dport 443 ct state new counter comment \"$e|qn\""
			echo "		$m ct mark and $GV_C != 0 ip daddr != @cache meta l4proto { tcp, udp } th dport 443 ct original packets 10 counter comment \"$e|cd\""
			echo "		$m ct mark and $GV_G != 0 ip daddr != @google meta l4proto { tcp, udp } th dport 443 ct state new counter comment \"$e|gn\""
			echo "		$m ct mark and $GV_G != 0 ip daddr != @google meta l4proto { tcp, udp } th dport 443 ct original packets 10 counter comment \"$e|gd\""
		fi
	done )
	r=$( echo "$devs" | while read -r e; do
		m=$( pd_match "$e" ); [ -n "$m" ] || continue
		if [ "$( pd_state $SC_MODES "$e" )" = on ]; then
			sc_rate_rule "$e" "$m"
			[ -n "$so" ] && echo "		$m ip daddr @cache tcp dport 443 tcp flags & (syn | ack) == syn ip saddr != @scb add @sca { ip saddr } add @scb { ip saddr }"
			[ -n "$so" ] && echo "		$m ip daddr @cache tcp dport 443 tcp flags & (syn | ack) == syn ip saddr @scb ip saddr != @sca ip saddr != @gact add @scopen { ip saddr } counter accept comment \"$e|op\""
			echo "		$m ip daddr @cache tcp dport 443 counter reject with tcp reset comment \"$e|rt\""
			echo "		$m ip daddr @cache udp dport 443 counter reject comment \"$e|ru\""
			[ -n "$gv" ] && echo "		$m ct mark and $GV_C != 0 tcp dport 443 counter reject with tcp reset comment \"$e|rt\""
			[ -n "$gv" ] && echo "		$m ct mark and $GV_C != 0 udp dport 443 counter reject comment \"$e|ru\""
		else
			echo "		$m ip daddr @cache accept"
			[ -n "$gv" ] && echo "		$m ct mark and $GV_C != 0 accept"
		fi
	done )
	if [ "$( pd_others $SC_MODES )" = on ]; then
		[ -n "$so" ] && r="$r
		ip daddr @cache tcp dport 443 tcp flags & (syn | ack) == syn ip saddr != @scb add @sca { ip saddr } add @scb { ip saddr }
		ip daddr @cache tcp dport 443 tcp flags & (syn | ack) == syn ip saddr @scb ip saddr != @sca ip saddr != @gact add @scopen { ip saddr } counter accept comment \"*|op\""
		r="$r
		ip daddr @cache tcp dport 443 counter reject with tcp reset comment \"*|rt\"
		ip daddr @cache udp dport 443 counter reject comment \"*|ru\""
		[ -n "$gv" ] && r="$r
		ct mark and $GV_C != 0 tcp dport 443 counter reject with tcp reset comment \"*|rt\"
		ct mark and $GV_C != 0 udp dport 443 counter reject comment \"*|ru\""
	fi
	o1=; o2=; o3=
	if [ -n "$so" ]; then
		if nft list set inet $SC_T scopen >/dev/null 2>&1; then soe=$( sc_opened ); else soe=$( cat $SC_OPENED 2>/dev/null ); fi
		soe=$( echo "$soe" | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' | sort -u | head -n 512 | awk '{ printf "%s%s", (NR > 1 ? ", " : ""), $0 }' )
		sod=; [ -n "$soe" ] && sod=" elements = { $soe }"
		o1="set gact { type ipv4_addr; flags dynamic,timeout; size 512; timeout 45s; }
		set sca { type ipv4_addr; flags dynamic,timeout; size 512; timeout 15s; }
		set scb { type ipv4_addr; flags dynamic,timeout; size 512; timeout 90s; }
		set scopen { type ipv4_addr; flags dynamic,timeout; size 512; timeout 7d;$sod }"
		o2="ct direction reply meta length gt 1000 ct mark and $GV_G != 0 update @gact { ip daddr }
		ct direction reply meta length gt 1000 ip saddr @google update @gact { ip daddr }
		ip saddr @scopen ip daddr @cache update @scopen { ip saddr }"
		o3="ip saddr @scopen ip daddr @cache meta l4proto { tcp, udp } th dport 443 ct original packets 10 counter comment \"open|od\"
		ip saddr @scopen ip daddr @cache counter accept comment \"open|oa\""
	fi
	[ -z "$gv" ] || o1="$o1
		set scslow { type ipv4_addr; flags timeout; timeout 2m; size 64; }"
	n6=; m6=; k6=
	x6=$( c6_nets6 )
	if [ -n "$x6" ]; then
		o1="$o1
		set cache6 { type ipv6_addr; flags interval; auto-merge; elements = { $x6 } }"
		r="$r
$( echo "$devs" | while read -r e; do
			[ "$( dev_kind "$e" )" = m ] || continue
			m=$( pd_match "$e" )
			if [ "$( pd_state $SC_MODES "$e" )" = on ]; then
				echo "		$m ip6 daddr @cache6 tcp dport 443 counter reject with tcp reset comment \"$e|r6t\""
				echo "		$m ip6 daddr @cache6 udp dport 443 counter reject comment \"$e|r6u\""
			else
				echo "		$m ip6 daddr @cache6 accept"
			fi
		done )"
		[ "$( pd_others $SC_MODES )" = on ] && r="$r
		ip6 daddr @cache6 tcp dport 443 counter reject with tcp reset comment \"*|r6t\"
		ip6 daddr @cache6 udp dport 443 counter reject comment \"*|r6u\""
	fi
	if c6_active; then
		m6=$( awk -v P=$C6_PORT0 'NF == 2 { n++; printf "%s%s : %d", (n > 1 ? ", " : ""), $1, P + n }' $C6_MAP )
		k6=$( echo "$devs" | while read -r e; do
			m=$( pd_match "$e" ); [ -n "$m" ] || continue
			if [ "$( pd_state $SC_MODES "$e" )" = on ]; then
				# NAT runs before forward. Let only an Auto trial use a direct cache connection.
				if [ -n "$gv" ] && [ "$(pd_mode "$SC_MODES" "$e")" = auto ]; then
					echo "		$m ip saddr @scslow tcp dport 443 ip daddr @cache return"
				fi
				echo "		$m meta nfproto ipv4 tcp dport 443 ip daddr @c6k counter redirect to :ip daddr map @c6 comment \"$e|r6\""
				echo "		$m meta nfproto ipv4 tcp dport 443 ip daddr @cache ip daddr != @c6no limit rate 4/minute burst 4 packets counter redirect to :$C6_LPORT comment \"$e|rl\""
				[ "$( dev_kind "$e" )" = m ] && echo "		$m meta nfproto ipv6 tcp dport 443 ip6 daddr @c6k6 counter redirect to :ip6 daddr map @c66 comment \"$e|r4\""
			else
				echo "		$m return"
			fi
		done )
		[ "$( pd_others $SC_MODES )" = on ] && k6="$k6
		meta nfproto ipv4 tcp dport 443 ip daddr @c6k counter redirect to :ip daddr map @c6 comment \"*|r6\"
		meta nfproto ipv4 tcp dport 443 ip daddr @cache ip daddr != @c6no limit rate 4/minute burst 4 packets counter redirect to :$C6_LPORT comment \"*|rl\"
		meta nfproto ipv6 tcp dport 443 ip6 daddr @c6k6 counter redirect to :ip6 daddr map @c66 comment \"*|r4\""
		no6=$( grep -E '^[0-9]+[.][0-9]+[.][0-9]+[.][0-9]+$' $C6_NO6 2>/dev/null | tr '\n' ',' | sed 's/,$//' ); e6=; [ -z "$no6" ] || e6="elements = { $no6 }"
		n6="set c6k { type ipv4_addr; elements = { $( awk 'NF == 2 { n++; printf "%s%s", (n > 1 ? ", " : ""), $1 }' $C6_MAP ) } }
		set c6no { type ipv4_addr; $e6 }
		map c6 { type ipv4_addr : inet_service; elements = { $m6 } }
		set c6k6 { type ipv6_addr; elements = { $( awk 'NF == 2 { n++; printf "%s%s", (n > 1 ? ", " : ""), $2 }' $C6_MAP ) } }
		map c66 { type ipv6_addr : inet_service; elements = { $( awk -v P=$C6_PORT0 'NF == 2 { n++; printf "%s%s : %d", (n > 1 ? ", " : ""), $2, P + 100 + n }' $C6_MAP ) } }
		chain luci_scnat {
			type nat hook prerouting priority dstnat - 5; policy accept;
$k6
		}"
	fi
	cat > "$WORK/sc.rules" <<-EOF
	table inet $SC_T
	delete table inet $SC_T
	table inet $SC_T {
		set cache {
			type ipv4_addr; flags interval; auto-merge;
			elements = { $nets }
		}
		set google {
			type ipv4_addr; flags interval; auto-merge;
			$( [ -n "$gnets" ] && echo "elements = { $gnets }" )
		}
		$o1
		chain luci_sccount {
			type filter hook forward priority filter - 6; policy accept;
			$o2
	$c
		}
		$n6
		chain luci_screfuse {
			type filter hook forward priority filter - 5; policy accept;
			$o3
			ct state established return
	$r
		}
	}
	EOF
	# Only the learned contents of scopen can change without a rule change.
	spec=$({
		sed '/set scopen /s/ elements = {.*}//' "$WORK/sc.rules"
		cut -d'|' -f1-4 "$SC_MODES"
		c6_sig
	} | md5sum | cut -c1-32)
	if [ -s "$SC_BUILT" ] && [ "$(cut -d' ' -f3 "$SC_BUILT")" = "$spec" ]; then
		live=$(sc_live_sig)
		if [ -n "$live" ] && [ "$live" = "$(cut -d' ' -f4 "$SC_BUILT")" ]; then return 0; fi
	fi
	sc_fold
	nft -f - < "$WORK/sc.rules" || { echo "ERROR: the rules were not accepted"; return 1; }
	echo "$( sc_now ) $( echo "$devs" | md5sum | cut -c1-32 ) $spec $(sc_live_sig)" > "$WORK/sc.built"
	mv "$WORK/sc.built" "$SC_BUILT"
	awk -F'|' '{ print $1 "|" $2 "," $3 "," $4 }' $SC_MODES > $SC_KEYS 2>/dev/null
	c6_sig > /tmp/zapret2.d/sc.c6
	return 0
}

SC_BASE=/etc/zapret2-luci/skipcache.base
SC_SAVE=/etc/zapret2-luci/skipcache.saved
SC_SAVE_T=/tmp/zapret2.d/sc.saved
SC_SAVE_AT=/tmp/zapret2.d/sc.saveat
SC_SAVE_EVERY=${DIAG_SC_SAVE_EVERY:-1800}

SC_KEYS=/tmp/zapret2.d/sc.keys

sc_sum_raw()
{
	{ sed 's/^/m|/' $SC_MODES 2>/dev/null; sed 's/^/k|/' $SC_KEYS 2>/dev/null; sed 's/^/b|/' "${1:-$SC_BASE}" 2>/dev/null; sc_counters | sed 's/^/c|/'; } |
		awk -F'|' -v HK="$( [ -s $SC_KEYS ] && echo 1 )" '
		function key(e) { return (e in mk) ? mk[e] : star }
		function bkey(e) { return (e in bk) ? bk[e] : bstar }
		function add(e, o,   i) { if (!(e in seen)) { seen[e] = 1; order[++n] = e } for (i = 1; i <= 7; i++) v[e, i] += $(o + i) }
		$1 == "m" { x = $3 "," $4 "," $5; if ($2 == "*") star = x; else mk[$2] = x; next }
		$1 == "k" { if ($2 == "*") bstar = $3; else bk[$2] = $3; next }
		$1 == "b" { if ($3 == key($2)) add($2, 3); next }
		$1 == "c" { if (HK == "" || key($2) == bkey($2)) add($2, 2) }
		END { for (j = 1; j <= n; j++) { e = order[j]; printf "%s|%s|%d|%d|%d|%d|%d|%d|%d\n", e, key(e), v[e, 1], v[e, 2], v[e, 3], v[e, 4], v[e, 5], v[e, 6], v[e, 7] } }'
}

sc_sum() { sc_sum_raw | cut -d'|' -f1,3-; }

sc_nonzero() { awk -F'|' '$3 + $4 + $5 + $6 + $7 + $8 + $9 > 0'; }

sc_put() { cat > "$1.new"; if cmp -s "$1.new" "$1"; then rm -f "$1.new"; else mkdir -p "$( dirname "$1" )"; mv -f "$1.new" "$1"; fi; }

sc_fold()
{
	local f=$SC_BASE
	if [ -z "$DIAG_SC_COUNTERS" ] && ! nft list chain inet $SC_T luci_sccount >/dev/null 2>&1; then
		if [ -s $SC_SAVE_T ]; then f=$SC_SAVE_T; elif [ -s $SC_SAVE ]; then f=$SC_SAVE; fi
	fi
	sc_sum_raw "$f" | sc_nonzero > "$WORK/sc.fold"
	sc_put $SC_BASE < "$WORK/sc.fold"
	sc_put $SC_SAVE < "$WORK/sc.fold"
	cp -f "$WORK/sc.fold" $SC_SAVE_T
}

sc_opened() { nft list set inet $SC_T scopen 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+' | sort -u; }

sc_save()
{
	local now t
	if nft list set inet $SC_T scopen >/dev/null 2>&1; then sc_opened | sc_put $SC_OPENED; fi
	sc_sum_raw | sc_nonzero > "$WORK/sc.save"
	cmp -s "$WORK/sc.save" $SC_SAVE_T && return 0
	cp -f "$WORK/sc.save" $SC_SAVE_T
	now=$( sc_now ); t=$( cat $SC_SAVE_AT 2>/dev/null )
	[ $(( now - ${t:-0} )) -ge $SC_SAVE_EVERY ] || return 0
	sc_put $SC_SAVE < "$WORK/sc.save"
	echo "$now" > $SC_SAVE_AT
}

sc_counters()
{
	if [ -n "$DIAG_SC_COUNTERS" ]; then cat "$DIAG_SC_COUNTERS" 2>/dev/null; return 0; fi
	nft list table inet $SC_T 2>/dev/null | awk '/counter packets/ && /comment "/ {
		p = 0; for (i = 1; i <= NF; i++) if ($i == "packets") p = $(i + 1)
		c = $0; sub(/.*comment "/, "", c); sub(/".*/, "", c)
		n = split(c, a, "|"); if (n != 2) next
		if (!(a[1] in seen)) { seen[a[1]] = 1; order[++k] = a[1] }
		v[a[1] SUBSEP a[2]] += p }
		END { for (i = 1; i <= k; i++) { e = order[i]; printf "%s|%d|%d|%d|%d|%d|%d|%d\n", e, v[e SUBSEP "cn"], v[e SUBSEP "qn"], v[e SUBSEP "cd"], v[e SUBSEP "gn"], v[e SUBSEP "gd"], v[e SUBSEP "rt"], v[e SUBSEP "ru"] } }'
}

sc_refused()
{
	sc_sum | awk -F'|' '{ t += $7; u += $8; n++ } END { if (n) printf "%d|%d\n", t, u }'
}

sc_is_on() { nft list chain inet $SC_T luci_screfuse 2>/dev/null | grep -q reject; }

sc_tick()
{
	local e own n g a changed= last now devs
	sc_migrate
	sc_wanted || { echo "the cache switch is off"; return 0; }
	now=$( sc_now )
	if ! sc_nets_ensure; then
		last=$( cat $SC_DISC 2>/dev/null )
		if [ $(( now - ${last:-0} )) -ge 3600 ]; then echo "$now" > $SC_DISC; sc_discover; fi
		sc_nets_ensure || { echo "no cache server of the provider known yet"; return 0; }
		sc_apply >/dev/null
		echo "the cache found, the table built"
		return 0
	fi
	devs=$( pd_devices $SC_MODES | md5sum | cut -c1-32 )
	if [ ! -s $SC_BUILT ] || ! grep -qE "^[^ ]+ [^ ]+ [0-9a-f]{32} " "$SC_BUILT" || [ "$( cut -d' ' -f2 $SC_BUILT )" != "$devs" ]; then
		sc_apply >/dev/null
		echo "rebuilt for the devices"
		return 0
	fi
	if [ "$( c6_sig )" != "$( cat /tmp/zapret2.d/sc.c6 2>/dev/null )" ]; then
		sc_apply >/dev/null
		echo "rebuilt: the relay to the cache over IPv6 is $( c6_active && echo on || echo off )"
		return 0
	fi
	a=; nft list set inet $SC_T scopen >/dev/null 2>&1 && a=1
	g=; gvn_ready && [ ! -f $SC_NOOPEN ] && g=1
	if [ "$a" != "$g" ]; then sc_apply >/dev/null; echo "rebuilt: the cache for a stuck player is $( [ -n "$g" ] && echo on || echo off )"; return 0; fi
	a=; nft list chain inet $SC_T luci_sccount 2>/dev/null | grep -q "ct mark" && a=1
	if gvn_ready; then g=1; else g=; fi
	if [ "$a" != "$g" ]; then
		sc_apply >/dev/null
		echo "rebuilt: the video servers by name $( [ -n "$g" ] && echo are || echo "are not" ) known"
		return 0
	fi
	if [ -n "$g" ] && [ "$(ff_rate_mode)" != off ]; then
		if ! nft list set inet "$SC_T" scslow >/dev/null 2>&1 || [ ! -f "$YT_RAM.rules237" ]; then
			sc_apply >/dev/null || return 1
			: > "$YT_RAM.rules237"
		fi
		sc_rate_tick
	fi
	# Rebuild pre-r227 rules once. A change of cache policy must never
	# reset existing downloads or interrupt established QUIC sessions.
	if ! nft list chain inet $SC_T luci_screfuse 2>/dev/null | grep -q 'ct state established return'; then
		sc_apply >/dev/null
		echo "the table put back"
		return 0
	fi
	sc_sum > "$WORK/sc.cnt"
	: > "$WORK/sc.chg"
	pd_devices $SC_MODES | while read -r e; do
		[ "$( pd_mode $SC_MODES "$e" )" = auto ] && [ "$( pd_state $SC_MODES "$e" )" = on ] || continue
		set -- $( grep "^$( pd_re "$e" )|" "$WORK/sc.cnt" | head -n 1 | awk -F'|' '{ print $2 + $3, $5 }' )
		n=${1:-0}; g=${2:-0}
		if [ "$n" -ge "$SC_AUTO_N" ] && [ "$g" = 0 ]; then
			echo "$e|$n" >> "$WORK/sc.chg"
		fi
	done
	while IFS='|' read -r e n; do
		own=$( pd_line $SC_MODES "$e" | cut -d'|' -f2 ); [ -n "$own" ] || own=-
		pd_set $SC_MODES "$e" "$own" off "refused $n times, not one connection to Google's servers: it does not move on, it gets the cache"
		zap_log "YouTube cache for $e (automatic): the cache refused $n times and not one connection to Google's servers - the device keeps waiting for the cache, so it gets the cache again"
		changed=1
	done < "$WORK/sc.chg"
	[ -n "$changed" ] && sc_apply >/dev/null
	sc_open_judge
	sc_save
	echo "checked"
	return 0
}

SC_LAST=/tmp/zapret2.d/sc.last
SC_WAIT=${DIAG_SC_WAIT:-5}
SC_VIDEOS=4
IOS_UA='com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)'

sc_api()
{
	if [ -n "$DIAG_YT_TEST" ]; then cat "$DIAG_YT_TEST/$1.$2" 2>/dev/null || cat "$DIAG_YT_TEST/$1" 2>/dev/null; return 0; fi
	curl -4 -s --max-time 10 "https://www.youtube.com/youtubei/v1/$1?prettyPrint=false" -H 'Content-Type: application/json' -A "$IOS_UA" \
		-d "{\"context\":{\"client\":{\"clientName\":\"IOS\",\"clientVersion\":\"20.10.4\",\"hl\":\"en\"}},\"videoId\":\"$2\"}" 2>/dev/null
}

sc_get()
{
	local out code t ok=0
	out=$( curl -4 -s -o /dev/null -L --max-redirs 3 -r 0-65535 $DIAG_CURL_OPT -A "$IOS_UA" --connect-timeout 4 --max-time $((SC_WAIT + 1)) \
		-w '%{http_code} %{time_starttransfer}' "$1" 2>/dev/null )
	code=${out%% *}
	t=$( echo "${out#* }" | awk '{ sub(",", "."); printf "%d", $1 * 1000 }' )
	case "$code" in 200|206) [ "$t" -gt 0 ] && [ "$t" -le $((SC_WAIT * 1000)) ] && ok=1 ;; esac
	echo "$ok ${t:-0} ${code:-000}" > "$2"
}

# Snapshot only known video destinations. Read-only even if accounting is off.
yt_flows()
{
	local file ct=${DIAG_CONNTRACK:-/proc/net/nf_conntrack}
	[ -r "$ct" ] || return 0
	{ nft list set inet "$GVN_T" gvdns4 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+'
	  nft list set inet "$GVN_T" gvdns6 2>/dev/null | awk '/ expires / {for(i=1;i<=NF;i++) if($i=="expires" && $(i-1) ~ /:/) print $(i-1)}'
	  [ ! -s "$C6_MAP" ] || awk '{print $1}' "$C6_MAP"
	  for file in "$YT_ISP" "$YT_NODES" "$C6_MAP"; do [ ! -s "$file" ] || awk '{print $2}' "$file"; done
	} > "$WORK/hosts"
	[ -s "$WORK/hosts" ] || return 0
	awk -v limit="${1:-128}" '
	function canonical(ip, i,a,n,p,z,h) {
		if(!index(ip,":")) return ip
		n=split(tolower(ip),a,":"); p=""
		for(i=1;i<=n;i++) {
			if(a[i]=="") {
				if(i>1 && i<n) for(z=0;z<9-n;z++) p=p "0000"
				else p=p "0000"
			} else {
				h="0000" a[i]; p=p substr(h,length(h)-3)
			}
		}
		return p
	}
	NR==FNR {known[canonical($1)]=1; next}
	($3=="tcp" && / ESTABLISHED /) || $3=="udp" {
		if(FNR>16384) exit
		f["dst"]=f["src"]=f["sport"]=f["dport"]=""
		k=0; a=b=-1; reply=mark=0
		for(i=1;i<=NF;i++) {
			if ($i ~ /^src=/) k++
			split($i,x,"=")
			if(k==1 && x[1] ~ /^(src|dst|sport|dport)$/) f[x[1]]=x[2]
			if(x[1]=="bytes") {if(k==1) a=x[2]; else b=x[2]}
			if(k==2 && x[1]=="sport") reply=x[2]+0
			if(x[1]=="mark") mark=x[2]+0
		}
		if (f["dport"]==443 && a>=0 && b>=65536 && (canonical(f["dst"]) in known)) {
			route=($3=="tcp" && reply>18500 && reply<=18700) ? "relay" :
				(int(mark/1048576)%2 ? "cache" : (int(mark/2097152)%2 ? "google" : "unknown"))
			print $3,f["src"],f["sport"],f["dst"],a,b,route
			if(++n>=limit) exit
		}
	}' "$WORK/hosts" "$ct"
}

# Sample cumulative counters once a minute. Reduce diagnostics under load.
YT_RAM=/tmp/zapret2.d/yt231
# Queue id and listener must both match. Rebinding starts a new baseline.
queue_sample()
{
	local proc=${DIAG_NFQ_PROC:-/proc/net/netfilter/nfnetlink_queue}
	[ -r "$proc" ] || { rm -f "$YT_RAM.queues"; return 0; }
	nft -t list ruleset 2>/dev/null | nfq_expected > "$WORK/owners"
	awk -v own="inet/${ZAPRET_NFT_TABLE:-zapret2}/" -v old="$YT_RAM.queues" -v now="$(date +%s)" '
		BEGIN {
			while((getline line < old)>0) {
				split(line,a," "); k=a[1] SUBSEP a[2] SUBSEP a[3]
				if(now>=a[7] && now-a[7]<=150) prev[k]=a[4]
			}
			close(old)
		}
		FILENAME==ARGV[1] {
			if(index($2,own)==1) group[$1]=($2==own "luci_ff"?"youtube":"main")
			else if($2~/^inet\/zapret2_autotune\// && !($1 in group)) group[$1]="test"
			next
		}
		NF>=7 {
			g=($1 in group)?group[$1]:"other"
			k=$1 SUBSEP $2 SUBSEP g; total=$6+$7
			delta=(k in prev && total>=prev[k]) ? total-prev[k] : 0
			printf "%s %s %s %.0f %.0f %s %d\n",$1,$2,g,total,delta,$3,now
		}' "$WORK/owners" "$proc" > "$WORK/qs" && mv "$WORK/qs" "$YT_RAM.queues"
}

# At most 4096 five-minute buckets in tmpfs. No URLs, domain names or remote IPs.
device_record()
{
	local now stamp pid tg=/tmp/zapret2.d/tg.stat
	now=$(date +%s)
	stamp=$(cat "$YT_RAM.seen" 2>/dev/null)
	pid=$(cat /tmp/zapret2.d/tg.pid 2>/dev/null)
	(
		umask 077
		: > "$WORK/delta"
		if [ -s "$YT_RAM.latest" ]; then
			awk -v now="$now" -v seen="${stamp:-0}" 'NF==8 && $1>seen && now>=$1 && now-$1<90 {
				print $1,$2,$5,$4,$6,$8
			}' "$YT_RAM.latest" > "$WORK/delta"
		fi
		if [ -s "$tg" ] && [ -n "$pid" ]; then
			awk -v old="$YT_RAM.tg" -v out="$WORK/tg" -v pid="$pid" -v now="$now" '
				BEGIN {
					while((getline line < old)>0) {
						split(line,a," "); if(a[1]==pid){at[a[2]]=a[3];rx[a[2]]=a[4];fail[a[2]]=a[5]}
					}
					close(old)
				}
				NR==1 {t=$1;if(t>now || now-t>120) exit}
				$1=="device" && $2~/^[0-9a-fA-F.:]+$/ {
					print pid,$2,t,$8,$5 > out
					dt=t-at[$2]; bytes=$8-rx[$2]; errors=$5-fail[$2]
					if(dt>0 && dt<=150 && bytes>=0 && errors>=0 && (bytes || errors))
						printf "%d %s tg %.0f 0 %d\n",t,$2,bytes/dt,errors
				}' "$tg" >> "$WORK/delta"
			[ ! -s "$WORK/tg" ] || mv "$WORK/tg" "$YT_RAM.tg"
		fi
		# Expire idle clients even when all traffic has stopped.
		[ -s "$WORK/delta" ] || [ -s "$YT_RAM.devices" ] || exit 0
		[ -e "$YT_RAM.devices" ] || : > "$YT_RAM.devices"
		awk -v now="$now" '
			NF==6 && $2~/^[0-9a-fA-F.:]+$/ {
				k=int($1/300) " " $2 " " $3
				if(!(k in n)) order[++cnt]=k
				n[k]++;rate[k]+=$4;bad[k]+=$5;err[k]+=$6
			}
			NF==7 && $1*300<=now && now-$1*300<86400 {
				k=$1 " " $2 " " $3
				if(!(k in n)) order[++cnt]=k
				n[k]+=$4;rate[k]+=$5;bad[k]+=$6;err[k]+=$7
			}
			END{for(i=1;i<=cnt && i<=4096;i++){
				k=order[i];printf "%s %d %.0f %d %d\n",k,n[k],rate[k],bad[k],err[k]
			}}' "$WORK/delta" "$YT_RAM.devices" > "$WORK/devices" &&
			mv "$WORK/devices" "$YT_RAM.devices" || return 1
		awk '$3!="tg" && $1>m {m=$1} END{if(m)print m}' "$WORK/delta" > "$WORK/seen"
		[ ! -s "$WORK/seen" ] || mv "$WORK/seen" "$YT_RAM.seen"
	)
}

device_history()
{
	case "$1" in 15|60|1440) ;; *) return 2 ;; esac
	[ -s "$YT_RAM.devices" ] || return 0
	awk -v now="$(date +%s)" -v span="$1" 'NF==7 && now>=$1*300 && now-$1*300<span*60 {
		k=$2 "|" $3;n[k]+=$4;v[k]+=$5;b[k]+=$6;e[k]+=$7
	} END{for(k in n) if(n[k]) printf "%s|%d|%.0f|%d|%d\n",k,n[k],v[k]/n[k],b[k],e[k]}' "$YT_RAM.devices" | sort | head -n 128
}

load_sample()
{
	local ct max drops
	ct=$(cat /proc/sys/net/netfilter/nf_conntrack_count 2>/dev/null)
	max=$(cat /proc/sys/net/netfilter/nf_conntrack_max 2>/dev/null)
	queue_sample
	drops=$(awk '$3=="main" || $3=="youtube" {n+=$5} END{print n+0}' "$YT_RAM.queues" 2>/dev/null)
	awk -v now="$(date +%s)" -v D="$YT_RAM.cpu" -v drops="${drops:-0}" -v ct="${ct:-0}" -v max="${max:-0}" '
		NR==1 {
			for(i=2;i<=9;i++) total+=$i
			idle=$5+$6
			cpu=soft="—"
			if((getline prev < D)>0) {
				split(prev,a," "); dt=total-a[1]
				if(dt>0) {
					cpu=int(100*(dt-idle+a[2])/dt)
					soft=int(100*($8-a[3])/dt)
				}
			}
			close(D)
			printf "%.0f %.0f %.0f %.0f\n",total,idle,$8,drops > D
			print cpu,soft,ct,max,(cpu+0>=85 || soft+0>=30 || (max && ct>=max*.85) || drops>0 ? "reduced" : "normal"),now
			exit
		}' /proc/stat > "$WORK/load"
	mv "$WORK/load" "$YT_RAM.load"
}

yt_analyse()
{
	awk -v now="$1" -v detail="${3:-}" '
		$1=="time" {step++; t=$2;next}
		(NF==6 || NF==7) && ($1=="tcp" || $1=="udp") {
			k=$1 SUBSEP $2 SUBSEP $3 SUBSEP $4
			if (!(k in first)) first[k]=t
			route[k]=($7==""?"unknown":$7)
			if(step>1 && last[k]==step-1 && t>at[k] && t-at[k]<=12 && $5>sent[k] && $6>rx[k]) {
				r=($6-rx[k])/(t-at[k])
				if(r>=250000 && r<=625000 && t-at[k]>=8 &&
					(!n[k] || (r>=mean[k]*.85 && r<=mean[k]*1.15))) {
					mean[k]=(mean[k]*n[k]+r)/(n[k]+1); n[k]++
				} else n[k]=0
				sum[k]+=r; samples[k]++
				if(r>=1500000) fast[$2]=1
			}
			if(last[k]==step-1 && $5>sent[k] && $6==rx[k] && t>at[k] && t-at[k]<=12) {
				stalls[k]++; samples[k]++; n[k]=0
			}
			last[k]=step; at[k]=t; sent[k]=$5; rx[k]=$6
		}
		END {for(k in samples) if(last[k]==step && samples[k]>=2) {
			split(k,f,SUBSEP)
			printf "%d %s %s %.0f %s %d %d %d\n",now,f[2],f[4],sum[k]/samples[k],f[1],(n[k]==4),fast[f[2]]+0,stalls[k]+0
			if(detail!="") printf "%d %s %s %s %s %.0f %s %d %d %d %d\n", now,f[2],f[3],f[4],f[1],
				sum[k]/samples[k],route[k],n[k]==4,stalls[k]+0,first[k],samples[k] > detail
		}}' "$2"
}

yt_sample()
{
	local i=0 now
	[ -r /proc/net/nf_conntrack ] && [ "$(ff_rate_mode)" != off ] || return 0
	grep -q reduced "$YT_RAM.load" 2>/dev/null && return 0
	[ "$(cat /proc/sys/net/netfilter/nf_conntrack_acct 2>/dev/null)" = 1 ] || return 0
	while [ "$i" -le 4 ]; do
		[ "$(ff_rate_mode)" != off ] || return 0
		now=$(date +%s)
		yt_flows 32 > "$WORK/current"
		[ -s "$WORK/current" ] || break
		echo "time $now" >> "$WORK/samples"
		cat "$WORK/current" >> "$WORK/samples"
		i=$((i+1))
		[ "$i" -gt 4 ] || sleep 8
	done
	[ "$i" -ge 3 ] && [ "$(ff_rate_mode)" != off ] || return 0
	umask 077
	: > "$WORK/detail"
	yt_analyse "$now" "$WORK/samples" "$WORK/detail" > "$WORK/latest"
	{ cat "$WORK/detail"; cat "$YT_RAM.flows" 2>/dev/null; } |
		awk -v now="$now" 'NF==11 && $1<=now && now-$1<3600 && ++n<=256' > "$WORK/flows"
	mv "$WORK/flows" "$YT_RAM.flows"
	mv "$WORK/latest" "$YT_RAM.latest"
	# One sample per active connection, at most 256 records without client IPs.
	{ awk '{print $1,$3,$5,$4,$6,$7,$8}' "$YT_RAM.latest"; cat "$YT_RAM.history" 2>/dev/null; } |
		awk -v t="$now" 'NF==7 && $1<=t && t-$1<3600 && NR<=256' > "$WORK/history"
	mv "$WORK/history" "$YT_RAM.history"
}

# A short-lived, local view of the existing sampler. Never export client IPs.
yt_devices()
{
	[ -s "$YT_RAM.latest" ] || return 0
	awk -v now="$(date +%s)" 'NF==8 && $1<=now && now-$1<=90 && ($5=="tcp" || $5=="udp") {
		k=$2 "|" $5; n[k]++; rate[k]+=$4; low[k]+=$6; gaps[k]+=$8; age[k]=now-$1
	} END {for(k in n) printf "%s|%d|%.0f|%d|%d|%d\n",k,n[k],rate[k],low[k],gaps[k],age[k]}' "$YT_RAM.latest" | sort
}

sc_capacity()
{
	awk '
		$1=="set" {s=$2; used=limit=0; elems=0}
		s~/^(gact|sca|scb|scopen|scslow)$/ {
			if($1=="size") limit=$2+0
			if($1=="elements") elems=1
			if(elems) for(i=1;i<=NF;i++) if($i~/^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+,?$/) used++
			if($1=="}" && !elems) {print "set|" s "|" used "|" limit; s=""}
			if(index($0,"}")) elems=0
		}'
}

# Compare only marks actually used in the same namespace. BusyBox awk
# has no portable bitwise AND or hexadecimal conversion.
pod_audit()
{
	awk '
		function ipv4(ip, a) {split(ip,a,"[.]");return ((a[1]*256+a[2])*256+a[3])*256+a[4]}
		function number(v, i,x) {
			if(v!~/^0x/) return v+0
			for(i=3;i<=length(v);i++) x=x*16+index("0123456789abcdef",substr(tolower(v),i,1))-1
			return x
		}
		function record_mark(pod,ns,v,clear, k) {
			if(v!~/^(0x[0-9a-fA-F]+|[0-9]+)$/) return
			v=number(v)
			if(clear) v=4294967295-v
			k=ns SUBSEP sprintf("0x%08x",v)
			if(pod) pm[k]=1; else zm[k]=1
		}
		function overlaps(a,b) {
			for(;a>0 && b>0;a=int(a/2)) {if(a%2 && b%2)return 1; b=int(b/2)}
			return 0
		}
		function warn(reason,detail) {
			if(!seen[reason,detail]++ && count++<12) print "risk|" reason "|" detail
		}
		FILENAME==ARGV[1] {
			if($1=="table") {table=$3; chain=""}
			if($1=="chain") chain=$2
			id=table "/" chain
			p=(tolower(id)~/podkop/)
			if(!p && table!~/^zapret2(_|$)/ && !/Zapret2 DNS/) next
			if(p) active=1
			if(/hook / && /priority /) {
				key=$0; sub(/^.*hook /,"",key); sub(/;.*/,"",key)
				if(p) ph[key]=id; else zh[key]=id
			}
			if(/dport 53([^0-9]|$)/ && /redirect|dnat/) {if(p) dns=id; else zdns=id}
			if(/mark/) gsub(/[()]/," ")
			for(i=2;i<NF;i++) if($i=="mark" && ($(i-1)=="ct" || $(i-1)=="meta")) {
				# Telegram explicitly yields to Podkop. This guard owns no mark.
				if(table=="zapret2_luci_tg" && chain~/^luci_tg(tp|nat)$/ && $NF=="return" &&
					$(i+1)~/^(and|&)$/ && $(i+2)=="0x00100000" && $(i+3)=="!=" && number($(i+4))==0) continue
				ns=$(i-1)
				op=$(i+1)
				# A match tests the mask. Only an in-place AND writes its complement.
				if(op=="and" || op=="&") {
					write=(i>4 && $(i-2)=="set" && $(i-3)=="mark" && $(i-4)==ns)
					record_mark(p,ns,$(i+2),write)
					if(write && $(i+3)~/^(or|xor|[|^])$/) record_mark(p,ns,$(i+4),0)
				} else if(op~/^(set|or|xor|[|^]|==|!=)$/) record_mark(p,ns,$(i+2),0)
				else record_mark(p,ns,op,0)
			}
			if(!p && /tproxy/ && /0x10000000/) tg=1
			next
		}
		FILENAME==ARGV[2] {
			if($1=="dnsmasq") {warn("dns","dnsmasq / " $2); next}
			if(tg && /lookup 251( |$)/ && !/fwmark 0x10000000\/0x10000000 /) warn("route","251")
			if(tg && /lookup 251( |$)/ && /fwmark 0x10000000\/0x10000000 /) rule=1
			if(tg && /^local (default|0[.]0[.]0[.]0\/0) dev lo/) route=1
			if(tolower($0)~/lookup .*podkop/ && /fwmark /) for(i=1;i<NF;i++) if($i=="fwmark") {
				split($(i+1),f,"/"); record_mark(1,"meta",f[1],0)
			}
			next
		}
		FILENAME==ARGV[3] {for(i=1;i<=NF;i++) excluded[tolower($i)]=1; next}
		{for(i=1;i<=NF;i++) {
			addr=tolower($i); sub(/\/32$/,"",addr)
			if(addr in excluded) matchdev[addr]=1
			else if(addr~/^[0-9.]+\/[0-9]+$/) {
				split(addr,cidr,"/"); if(cidr[2]>32) continue
				block=2^(32-cidr[2])
				for(ip in excluded) if(ip~/^[0-9.]+$/ && int(ipv4(ip)/block)==int(ipv4(cidr[1])/block)) matchdev[ip]=1
			}
		}}
		END {
			for(i in pm) for(j in zm) {
				split(i,a,SUBSEP); split(j,b,SUBSEP)
				if(a[1]==b[1] && overlaps(number(a[2]),number(b[2]))) warn("mark",a[1] " " a[2] " / " b[2])
			}
			for(i in ph) if(i in zh) warn("chain",ph[i] " / " zh[i])
			if(dns && zdns) warn("dns",dns " / " zdns)
			if(tg && (!rule || !route)) warn("route","251")
			for(ip in matchdev) hits++
			if(hits) warn("device",hits)
			print "pod|" (active?"active":"unknown")
		}' "$WORK/nft" "$WORK/routes" "$WORK/excluded" "$WORK/poddevices"
}

network_monitor()
{
	local now pid servers proto proc=/proc/net/netfilter/nfnetlink_queue
	now=$(date +%s)
	echo "time|$now"
	if ff_offload_on || [ -n "$(hw_accel)" ]; then echo "visibility|offload"
	elif [ "$(cat /proc/sys/net/netfilter/nf_conntrack_acct 2>/dev/null)" != 1 ]; then echo "visibility|accounting"; fi
	awk -v now="$now" 'now>=$7 && now-$7<=150 {print "queue|" $1 "|" $3 "|" $5 "|" $6 "|" now-$7}' "$YT_RAM.queues" 2>/dev/null
	if ! pidof nfqws2 >/dev/null; then echo 'zap|stopped'
	elif [ -r "$proc" ] && nft -t list table inet "${ZAPRET_NFT_TABLE:-zapret2}" > "$WORK/rules" 2>/dev/null; then
		nfq_expected < "$WORK/rules" > "$WORK/expected"
		awk 'FILENAME==ARGV[1] {q[$1]=1;next} {n++; if(!($1 in q)) missing++}
			END{print "zap|" (n ? (missing?"missing":"ok"):"unknown") "|" missing+0 "|" n+0}' "$proc" "$WORK/expected"
	else echo 'zap|unknown'; fi
	yt_devices | cut -d'|' -f2- | sed 's/^/video|/'
	if [ ! -f /etc/zapret2-luci/tg.on ]; then echo 'tg|off'
	else
		pid=$(cat /tmp/zapret2.d/tg.pid 2>/dev/null)
		if echo "$pid" | grep -qE '^[0-9]+$' && grep -q 'tgws.uc' "/proc/$pid/cmdline" 2>/dev/null && nft list chain inet zapret2_luci_tg luci_tgnat >/dev/null 2>&1; then
			awk -v now="$now" 'NR==1 {fresh=($1<=now && now-$1<90)}
				$1=="health" {rate[$2]=$4} $1=="quality" && $13==1 {host=$2; t=$14}
				END{print "tg|ok|" (fresh && t>0 && t<=now && now-t<90 ? rate[host]+0 : 0)}' /tmp/zapret2.d/tg.stat 2>/dev/null || echo 'tg|ok'
		else echo 'tg|stopped'; fi
	fi
	if ! is_gl; then
		if [ -s /tmp/zapret2.d/encrypted-dns.live ]; then
			awk -F'|' -v now="$now" 'NR==1 {print "dns|" $2 "|" $3 "|" $4 "|" now-$1}' /tmp/zapret2.d/encrypted-dns.live
		elif pidof dnsmasq >/dev/null; then echo 'dns|running'
		else echo 'dns|unknown'; fi
	fi
	if [ -f /etc/config/podkop ]; then
		if nft -t -y list ruleset > "$WORK/nft" 2>/dev/null || nft -t list ruleset > "$WORK/nft" 2>/dev/null; then
			{ ip -4 rule show; ip -4 route show table 251; } > "$WORK/routes" 2>/dev/null
			servers=$(uci -q get 'dhcp.@dnsmasq[0].server')
			proto=$(cut -d'|' -f1 /etc/zapret2-luci/encrypted-dns.active 2>/dev/null)
			case "$proto" in
				doh|dot) echo "$servers" | grep -Eq '(^| )127[.]0[.]0[.]42(#53)?( |$)' && echo "dnsmasq $proto" >> "$WORK/routes" ;;
			esac
			uci -q get "$ZAPRET_CFG_SEC.DEV_EXCLUDE" > "$WORK/excluded"
			uci -q show podkop | sed -nE '/\.(routing_excluded_ips|source_ip|source_ips|exclude_ip|exclude_ips|excluded_ips|fully_routed_ips|fully_routed_ips_list)=/s/^[^=]+=//p' | tr -d "'" > "$WORK/poddevices"
			pod_audit
		else echo 'pod|unknown'; fi
	fi
	if [ -s "$YT_RAM.load" ]; then
		awk -v now="$now" '{print "load|" $5 "|" $1 "|" $2 "|" $3 "|" $4 "|" now-$6}' "$YT_RAM.load"
	fi
	nft list table inet "$SC_T" 2>/dev/null | sc_capacity
}


yt_quality()
{
	[ -s "$YT_RAM.history" ] || return 0
	awk -v now="$(date +%s)" 'now>=$1 && now-$1<3600 {
		k=$2 " " $3; v=$4; i=++n[k]; bad[k]+=$5; parallel[k]+=($5 && $6); stalls[k]+=$7
		while(i>1 && a[k,i-1]>v){a[k,i]=a[k,i-1];i--}
		a[k,i]=v
	} END {for(k in n) printf "%s %d %.0f %d %d %d\n",k,n[k],(a[k,int((n[k]+1)/2)]+a[k,int((n[k]+2)/2)])/2,bad[k],parallel[k],stalls[k]}' "$YT_RAM.history" |
		sort -k3,3nr | head -n 16
}

# Resolve a small redirect first. Only the same class of signed HTTPS
# video endpoints is allowed. Do not mix redirect timings into the pair.
yt_target()
{
	local url="$1" redirect hop
	for hop in 1 2 3; do
		redirect=$(curl -4 -s -A "$IOS_UA" --max-time 4 --max-filesize 1024 -r 0-1023 \
			-o /dev/null -w '%{redirect_url}' "$url" 2>/dev/null)
		if [ -z "$redirect" ]; then printf '%s\n' "$url"; return 0; fi
		printf '%s\n' "$redirect" | grep -Eq '^https://rr[0-9]+---sn-[a-z0-9-]+\.googlevideo\.com/videoplayback\?[^[:space:]]+$' || return 1
		url=$redirect
	done
	return 1
}

yt_pair()
{
	local url fmt
	url=$(yt_target "$1") || { echo unavailable; return 1; }
	fmt='%{http_code} %{num_connects} %{size_download} %{time_total} %{remote_ip} %{time_starttransfer}\n'
	set -- -4 -s -A "$IOS_UA" --max-time 10 --connect-timeout 4 -o /dev/null -w "$fmt"
	{ curl "$@" --max-filesize 6000000 -r 0-5999999 "$url" --next \
		"$@" --max-filesize 15000000 -r 0-14999999 "$url" 2>/dev/null; echo "rc $?"; } |
		awk '$1=="rc" {rc=$2;next}
		NR==1 {ip=$5}
		{gsub(",",".",$4); seconds=$4+0; if($1!=206 || $5!=ip || seconds<=0 || $3<=0) bad=1
		 if(NR==1 && $3!=6000000) bad=1
		 if(NR==2 && ($2!=0 || ($3!=15000000 && seconds<9.9))) bad=1
		 gsub(",",".",$6); ttfb[NR]=$6*1000; bytes=$3
		 if(seconds>0) rate[NR]=$3*8/1000000/seconds}
		END {if(NR!=3 || bad || (rc!=0 && rc!=28) || (rc==0 && bytes!=15000000)) print "unavailable"
		     else printf "pair %.2f %.2f %d %d %.0f %.0f\n", rate[1],rate[2],bytes,rc,ttfb[1],ttfb[2]}'
}

# Only the autotune process supplies the isolated port map. Keep the
# signed playback URL in this process and publish only numeric results.
yt_finalists()
{
	local url ports idx pass result code bytes first total rc ip ref= start=0 cpu busy
	[ -r /tmp/zapret2.d/autotune/hm.video ] || return 0
	url=$(sc_api player aqz-KE-bpKQ | jsonfilter -e '@.streamingData.adaptiveFormats[@.itag=137 || @.itag=136 || @.itag=135].url' 2>/dev/null |
		grep -E '^https://rr[0-9]+---sn-[a-z0-9-]+\.googlevideo\.com/videoplayback\?[^[:space:]]+$' | head -n1)
	[ -n "$url" ] || return 0
	url=$(yt_target "$url") || return 0
	if [ -n "$YT_LONG" ]; then
		awk -v p="$YT_LONG" '$2==p && p~/^[0-9]+-[0-9]+$/ {found=1} END{exit !found}' /tmp/zapret2.d/autotune/hm.video || return 1
		result=$(curl -4 -s -A "$IOS_UA" --local-port "$YT_LONG" --max-time 65 --connect-timeout 4 \
			--speed-limit 1024 --speed-time 8 --limit-rate 500000 --max-filesize 30000000 \
			-r 0-29999999 -o /dev/null -w '%{http_code} %{size_download} %{time_total}' "$url" 2>/dev/null)
		rc=$?
		read -r code bytes total <<-EOF
		$result
		EOF
		case "$code:$rc:$bytes" in
			429:*) echo limited ;;
			206:0:30000000) echo ok ;;
			206:28:*) echo stall ;;
			*) echo unknown ;;
		esac
		return 0
	fi
	for pass in 1 2; do
		while read -r idx ports; do
			echo "$idx $ports" | grep -Eq '^[0-9]+ [0-9]+-[0-9]+$' || continue
			[ "$(date +%s)" -lt "$YT_DEADLINE" ] || return 0
			cpu=$(head -n1 /proc/stat)
			result=$(curl -4 -s -A "$IOS_UA" --local-port "$ports" --max-time 5 --connect-timeout 3 \
				--max-filesize 7500000 -r "$start-$((start+7499999))" -o /dev/null \
				-w '%{http_code} %{size_download} %{time_starttransfer} %{time_total} %{remote_ip}' "$url" 2>/dev/null)
			rc=$?
			read -r code bytes first total ip <<-EOF
			$result
			EOF
			# Keep every attempt, including failures. Do not mix different endpoints.
			if [ -n "$ip" ] && [ -z "$ref" ]; then ref=$ip; fi
			if [ "$code" = 429 ]; then rc=limited
			elif [ -n "$ip" ] && [ "$ip" != "$ref" ]; then rc=changed
			elif [ "$rc" = 28 ] && [ "$code" = 206 ] && [ "$bytes" -gt 0 ]; then rc=partial
			elif [ "$rc" = 28 ]; then rc=timeout
			elif [ "$code" != 206 ] || [ "$rc" != 0 ] || [ "$bytes" != 7500000 ]; then rc=error
			fi
			busy=$(awk -v prev="$cpu" 'NR==1 {
				split(prev,a," "); for(i=2;i<=9;i++) dt+=$i-a[i]
				if(dt>0) print int(100*(dt-$5-$6+a[5]+a[6])/dt); else print 50; exit
			}' /proc/stat)
			echo "$idx ${bytes:-0} ${first:-0} ${total:-0} $rc ${busy:-50}"
		done < /tmp/zapret2.d/autotune/hm.video
		start=7500000
	done
}

# Separate manual test. Use one connection in ascending order, then
# independent connections in reverse order. No URL reaches the log.
yt_matrix()
{
	local url="$1" n cap fmt
	fmt='%{http_code} %{num_connects} %{size_download} %{time_total} %{time_starttransfer} %{remote_ip} %{exitcode}\n'
	set --
	for n in 1 5 10 15 25; do
		cap=$((n*1000000))
		[ $# = 0 ] || set -- "$@" --next
		set -- "$@" -4 -s -A "$IOS_UA" --max-time 6 --max-filesize "$cap" -r "0-$((cap-1))" -o /dev/null -w "$fmt" "$url"
	done
	curl "$@" 2>/dev/null
	for n in 25 15 10 5 1; do
		cap=$((n*1000000))
		curl -4 -s -A "$IOS_UA" --max-time 6 --max-filesize "$cap" -r "0-$((cap-1))" -o /dev/null -w "$fmt" "$url" 2>/dev/null
	done
}

# One minute on the active strategy, video-only ranges, no playback URL in logs.
yt_load()
{
	local profile="$1" rc cap url offset errors=0 last=0 i=0 start elapsed sample code bytes total=0 good=0 bad=0
	case "$profile" in 1440) cap=7500000 ;; 2160) cap=15625000 ;; pair|matrix) ;; *) return 2 ;; esac
	local urls other
	urls=$(sc_api player aqz-KE-bpKQ | jsonfilter -e '@.streamingData.adaptiveFormats[@.itag=137 || @.itag=136 || @.itag=135].url' 2>/dev/null |
		grep -E '^https://rr[0-9]+---sn-[a-z0-9-]+\.googlevideo\.com/videoplayback\?[^[:space:]]+$' | awk -F/ '!seen[$3]++' | head -n2)
	url=$(printf '%s\n' "$urls" | head -n1)
	[ -n "$url" ] || { echo unavailable; return 1; }
	if [ "$profile" = matrix ]; then
		url=$(yt_target "$url") || { echo unavailable; return 1; }
		echo matrix
		yt_matrix "$url"
		# A second advertised endpoint gets a separate small control, never
		# mixed with the ascending/descending comparison on the first one.
		other=$(printf '%s\n' "$urls" | sed -n 2p)
		if [ -n "$other" ]; then
			other=$(yt_target "$other") || return 0
			curl -4 -s -A "$IOS_UA" --max-time 5 --max-filesize 1000000 -r 0-999999 -o /dev/null \
				-w '%{http_code} %{num_connects} %{size_download} %{time_total} %{time_starttransfer} %{remote_ip} %{exitcode}\n' "$other" 2>/dev/null
		fi
		return 0
	fi
	if [ "$profile" = pair ]; then yt_pair "$url"; return $?; fi
	while [ "$i" -lt 12 ]; do
		start=$(date +%s)
		offset=$((i % 3 * cap))
		sample=$(curl -4 -sL --proto-redir =https --max-redirs 3 -A "$IOS_UA" \
			--max-time 5 --max-filesize "$cap" -r "$offset-$((offset+cap-1))" \
			-o /dev/null -w '%{http_code} %{size_download}' "$url" 2>/dev/null)
		rc=$?
		set -- $sample
		code=$1; bytes=$2
		# A failed redirect target leaves the previous HTTP 302 in curl.
		# Preserve the transport error and continue the remaining samples.
		case "$rc" in
			0) case "$code" in 200|206) ;; *) echo "http $code"; return 1 ;; esac ;;
			63) echo unavailable; return 1 ;;
			*)
				errors=$((errors+1)); last=$rc
				case "$code" in 200|206) ;; *) bytes=0 ;; esac
				;;
		esac
		case "$bytes" in ''|*[!0-9]*) echo unavailable; return 1 ;; esac
		if [ "$rc" = 0 ] && [ "$bytes" -lt "$cap" ]; then echo unavailable; return 1; fi
		total=$((total + bytes))
		if [ "$bytes" -ge "$cap" ]; then good=$((good+1)); fi
		if [ "$bytes" -lt 65536 ]; then bad=$((bad+1)); fi
		i=$((i+1))
		elapsed=$(($(date +%s)-start))
		if [ "$elapsed" -ge 0 ] && [ "$elapsed" -lt 5 ]; then sleep $((5-elapsed)); fi
	done
	echo "done $profile $total $good $bad $errors $last"
}

sc_measure()
{
	local by=${2:-check} v r url host rr c1 c2 i=0 cok=0 cn=0 gok=0 gn=0 st=off ip gip
	sc_is_on && st=on
	if ! ${DIAG_NFQ_CHECK:-pidof nfqws2} >/dev/null 2>&1; then echo "#sc-skip|stopped"; return 0; fi
	v=$( sc_api next "${YT_VIDEOS%% *}" | grep -oE '"videoId":"[A-Za-z0-9_-]{11}"' | sed 's/.*:"//; s/"$//' | awk '!s[$0]++' | head -n 30 )
	[ -n "$v" ] || v=$YT_VIDEOS
	v=$( echo "$v" | tr ' ' '\n' | awk -v S=$$ 'BEGIN { srand(S % 32768) } NF { print rand(), $0 }' | sort -n | head -n $SC_VIDEOS | cut -d' ' -f2 )
	: > "$WORK/sc.isp"; : > "$WORK/sc.goog"
	for v in $v; do
		r=$( sc_api player "$v" )
		url=$( echo "$r" | grep -oE '"url":"https://rr[0-9]+---sn-[a-z0-9-]+\.googlevideo\.com/videoplayback[^"]*"' | head -n 1 | sed 's/^"url":"//; s/"$//; s/\\u0026/\&/g' )
		[ -n "$url" ] || continue
		host=$( echo "$url" | sed -E 's#^https://([^/]+)/.*#\1#' )
		rr=${host%%---*}
		c1=$( echo "$host" | sed -E 's/^rr[0-9]+---(sn-[a-z0-9-]+)\.googlevideo\.com$/\1/' )
		c2=$( echo "$url" | grep -oE '[?&]mn=[^&]*' | sed 's/.*mn=//; s/%2C/ /g; s/,/ /g' | tr ' ' '\n' | grep -vx "$c1" | grep . | head -n 1 )
		yt_isp "$c1" && [ -n "$c2" ] || continue
		i=$((i + 1))
		ip=$( yt_ips "$host" | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' | head -n 1 )
		[ -n "$ip" ] && echo "$host $ip" >> "$WORK/sc.isp"
		gip=$( yt_ips "$rr---$c2.googlevideo.com" | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' | head -n 1 )
		[ -n "$gip" ] && echo "$gip" >> "$WORK/sc.goog"
		sc_get "$url" "$WORK/sc.c$i" &
		sc_get "$( echo "$url" | sed "s#://$host/#://$rr---$c2.googlevideo.com/#" )" "$WORK/sc.g$i" &
		wait
		set -- $( cat "$WORK/sc.c$i" ) $( cat "$WORK/sc.g$i" )
		echo "  $v: the provider's cache ($host) $( [ "$1" = 1 ] && echo ok || echo fail ) ${2} ms http $3 | Google ($rr---$c2) $( [ "$4" = 1 ] && echo ok || echo fail ) ${5} ms http $6"
		cn=$((cn + 1)); gn=$((gn + 1)); cok=$((cok + $1)); gok=$((gok + $4))
	done
	if [ $cn = 0 ]; then echo "#sc-skip|nocache"; return 0; fi
	[ -s "$WORK/sc.isp" ] && { cat "$WORK/sc.isp" $YT_ISP 2>/dev/null | awk '!s[$1]++' > $YT_ISP.new && mv -f $YT_ISP.new $YT_ISP; }
	[ -s "$WORK/sc.goog" ] && sc_gnets_add $( cat "$WORK/sc.goog" )
	echo "$( date +%s )|$cok|$cn|$gok|$gn|$st|$st|$by" > $SC_LAST
	echo "#sc|$cok|$cn|$gok|$gn|$st|$st|$by"
	return 0
}

do_skipcache()
{
	local n
	case "$1" in
		mode)
			case "$3" in on|off|auto|default) ;; *) echo "usage: diag.sh skipcache mode <entry|others> on|off|auto|default"; return 2 ;; esac
			[ "$2" = others ] && [ "$3" = default ] && set -- "$1" "$2" auto
			sc_migrate
			pd_setmode $SC_MODES "$2" "$3" "$SC_TESTING" || return $?
			sc_apply || return 1
			apply_cron_task_skipcache
			sc_nets_ensure || echo "no cache server of the provider is known yet: it is looked for by itself (or run the YouTube check)"
			echo "$2: $3"
			;;
		on)
			sc_migrate
			sc_nets_ensure || { echo "ERROR: no cache server of the provider is known yet: run the YouTube check first"; return 3; }
			pd_setmode $SC_MODES others on
			sc_apply || return 1
			apply_cron_task_skipcache
			echo "the provider's cache is not used: $( tr '\n' ' ' < $SC_NETS )"
			;;
		off)
			mkdir -p "$( dirname $SC_MODES )"
			echo "*|off|off|$( sc_now )||" > $SC_MODES
			rm -f $SC_DEVS $SC_BUILT $SC_BASE $SC_SAVE $SC_SAVE_T $SC_SAVE_AT $SC_KEYS
			nft delete table inet $SC_T 2>/dev/null
			apply_cron_task_skipcache
			echo "the provider's cache is used again"
			;;
		hide)
			case "$2" in
				on|off|auto) mkdir -p "$( dirname $SC_HIDE )"; echo "$2" > $SC_HIDE; [ "$2" = auto ] && rm -f $SC_ALT ;;
				*) echo "usage: diag.sh skipcache hide auto|on|off"; return 2 ;;
			esac
			gvn_apply >/dev/null 2>&1
			sc_hide_status
			;;
		open)
			case "$2" in
				on) rm -f $SC_NOOPEN $SC_OPENV $SC_OPENW ;;
				off) mkdir -p "$( dirname $SC_NOOPEN )"; : > $SC_NOOPEN; rm -f $SC_OPENED $SC_OPENV $SC_OPENW ;;
				*) echo "usage: diag.sh skipcache open on|off"; return 2 ;;
			esac
			sc_apply >/dev/null 2>&1
			sc_open_status
			;;
		via6)
			case "$2" in
				on) rm -f $C6_OFF ;;
				off) mkdir -p "$( dirname $C6_OFF )"; : > $C6_OFF ;;
				again) rm -f $C6_AT $C6_MAP ;;
				*) echo "usage: diag.sh skipcache via6 on|off|again"; return 2 ;;
			esac
			c6_apply >/dev/null 2>&1; gvn_apply >/dev/null 2>&1; sc_apply >/dev/null 2>&1
			c6_status
			;;
		apply)
			c6_apply >/dev/null 2>&1
			gvn_apply >/dev/null 2>&1
			sc_apply
			apply_cron_task_skipcache
			;;
		tick)
			sc_tick
			;;
		measure)
			case "$2" in ''|switch) ;; *) echo "usage: diag.sh skipcache measure [switch] [autotune|blockcheck|check]"; return 2 ;; esac
			case "$3" in ''|autotune|blockcheck|check) ;; *) echo "usage: diag.sh skipcache measure [switch] [autotune|blockcheck|check]"; return 2 ;; esac
			sc_measure "$2" "$3"
			;;
		status)
			sc_migrate
			tick_watchdog
			tick_status
			gvn_status
			sc_hide_status
			c6_status
			sc_open_status
			sc_rates | head -n 1 | awk '{print "plateau|" $2 "|" $3 "|" $4}'
			if sc_is_on; then echo "sc|on"; else echo "sc|off"; fi
			[ -s $SC_NETS ] && echo "nets|$( tr '\n' ',' < $SC_NETS | sed 's/,$//' )"
			[ -s $YT_ISP ] && echo "found|$( awk '{ printf "%s%s", (NR > 1 ? "," : ""), $1 }' $YT_ISP )"
			[ -s $SC_BUILT ] && echo "built|$( cut -d' ' -f1 $SC_BUILT )"
			pd_status $SC_MODES
			sc_sum | sed 's/^/cnt|/'
			n=$( sc_refused )
			[ -n "$n" ] && echo "refused|$n"
			[ -s $SC_LAST ] && echo "last|$( cat $SC_LAST )"
			;;
		*)
			echo "usage: diag.sh skipcache status|mode <entry|others> on|off|auto|default|on|off|apply|tick|measure"; return 2 ;;
	esac
	return 0
}

PIN_HOSTS=${DIAG_PIN_HOSTS:-/tmp/hosts/zapret2-luci-pin}
PIN_NEW=/tmp/zapret2.d/pin.new
PIN_LOCK=/tmp/zapret2.d/pin.lock
PIN_RST=/tmp/zapret2.d/pin.restart
PIN_EVERY=${DIAG_PIN_EVERY:-1800}
PIN_MAXC=${DIAG_PIN_MAXC:-8}

pin_on() { [ ! -f $PIN_OFF ]; }

PIN_YT='(^|[.])(youtube[.]com|youtu[.]be|ytimg[.]com|googlevideo[.]com|ggpht[.]com|youtubei[.]googleapis[.]com|youtube[.]googleapis[.]com)$'

pin_ok() { valid_domain "$1" || return 1; echo "$1" | grep -qE "$PIN_YT" && return 1; return 0; }

pin_try() { if [ -n "$DIAG_PIN_PROBE" ]; then "$DIAG_PIN_PROBE" "$1" "$2" "$3"; else yt_hs "$1" "$2" "$3"; fi; }

pin_lock()
{
	local t
	mkdir $PIN_LOCK 2>/dev/null && { pd_now > $PIN_LOCK/t; return 0; }
	t=$( cat $PIN_LOCK/t 2>/dev/null )
	[ $(( $( pd_now ) - ${t:-0} )) -gt 600 ] 2>/dev/null || return 1
	rm -rf $PIN_LOCK; mkdir $PIN_LOCK 2>/dev/null && { pd_now > $PIN_LOCK/t; return 0; }
	return 1
}
pin_unlock() { rm -rf $PIN_LOCK; }

pin_dns()
{
	if [ -n "$DIAG_DNS_TEST" ]; then resolve_plain "$1" 127.0.0.1; else resolve_ips "$1"; fi |
		awk '!f && /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ { print; f = 1 }'
}

pin_line() { grep "^$( pd_re "$1" )|" $PIN_LIST 2>/dev/null | head -n 1; }

pin_put()
{
	mkdir -p "$( dirname $PIN_LIST )"
	{ grep -v "^$( pd_re "$1" )|" $PIN_LIST 2>/dev/null; echo "$1|$2|$3|$4|$5|$6|$7"; } > $PIN_LIST.new && mv -f $PIN_LIST.new $PIN_LIST
}

pin_note()
{
	pin_ok "$1" || return 0
	echo "$1|$2" >> $PIN_NEW
}

pin_merge()
{
	local d s
	[ -s $PIN_NEW ] || return 0
	mv -f $PIN_NEW $PIN_NEW.m
	while IFS='|' read -r d s; do
		pin_ok "$d" || continue
		[ -n "$( pin_line "$d" )" ] || pin_put "$d" "$s" 0 - "" "" "noted by a check"
	done < $PIN_NEW.m
	rm -f $PIN_NEW.m
	apply_cron_task_skipcache
}

pin_group()
{
	local s
	s=$( echo "$1" | awk -F. '{ print $(NF - 1) "." $NF }' )
	case "$s" in
		google.com|googleapis.com|youtube.com|youtu.be|gstatic.com|ggpht.com|googleusercontent.com|ytimg.com|doubleclick.net|googleadservices.com|google.ru) echo google ;;
		instagram.com|cdninstagram.com|facebook.com|fbcdn.net|facebook.net|fb.com|whatsapp.com|whatsapp.net) echo meta ;;
		*) echo "$s" ;;
	esac
}

pin_cands()
{
	local d=$1 bad=" $2 " g n s
	g=$( pin_group "$d" )
	{
		for s in cloudflare google adguard; do resolve_doh "$d" $s; done
		case "$g" in
			google) n="www.googleapis.com youtube.googleapis.com www.google.com www.youtube.com www.gstatic.com" ;;
			meta)   n="www.instagram.com i.instagram.com static.cdninstagram.com www.facebook.com" ;;
			*)      n="www.$g $g" ;;
		esac
		n="$n $( cut -d'|' -f1 $PIN_LIST 2>/dev/null | while read -r s; do [ "$s" != "$d" ] && [ "$( pin_group "$s" )" = "$g" ] && echo "$s"; done )"
		for s in $n; do [ "$s" = "$d" ] && continue; resolve_plain "$s" 127.0.0.1; resolve_doh "$s" cloudflare; done
	} | awk -v B="$bad" -v M="$PIN_MAXC" '/^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ && !/^198\.1[89]\./ && !s[$0]++ && index(B, " " $0 " ") == 0 && n < M + 0 { print; n++ }'
}

pin_search()
{
	local c n=0
	for c in $( pin_cands "$1" "$2" ); do
		n=$((n + 1))
		set -- "$1" "$2" $( pin_try "$1" "$c" 3 )
		[ "$3" = 3 ] && [ "$4" = 3 ] && { echo "$c $5 $n"; return 0; }
	done
	echo "- - $n"
}

pin_worker() { [ -x "$EXE_DIR/tg.sh" ] && [ -z "$DIAG_PIN_PROBE$DIAG_DNS_TEST" -o -n "$DIAG_PIN_WORKER" ] && "$EXE_DIR/tg.sh" "auto-$1" "$2" >/dev/null 2>&1; return 0; }

pin_check()
{
	local d=$1 l src ip since dns why now w= best
	now=$( pd_now )
	l=$( pin_line "$d" )
	src=$( echo "$l" | cut -d'|' -f2 ); [ -n "$src" ] || src=user
	ip=$( echo "$l" | cut -d'|' -f4 ); [ "$ip" = - ] && ip=
	since=$( echo "$l" | cut -d'|' -f5 ); dns=$( echo "$l" | cut -d'|' -f6 ); why=$( echo "$l" | cut -d'|' -f7 )
	if [ -n "$ip" ]; then
		set -- $( pin_try "$d" "$ip" 2 )
		if [ "${1:-0}" -ge 1 ]; then
			pin_put "$d" "$src" "$now" "$ip" "$since" "$dns" "$why"
			pin_worker del "$d"
			echo "$d: $ip (pinned) answers ($1/$2)"
			return 0
		fi
		w="the pinned $ip stopped answering"
		best=$( pin_search "$d" "$ip $dns" )
	else
		dns=$( pin_dns "$d" )
		if [ -z "$dns" ]; then
			pin_put "$d" "$src" "$now" - "" "" "no address from the router's DNS"
			echo "$d: no address from the router's DNS"; return 0
		fi
		if is_fakeip "$dns"; then
			pin_put "$d" "$src" "$now" - "" "$dns" "a proxy on the router answers it: not pinned"
			echo "$d: a proxy on the router answers it ($dns), not pinned"; return 0
		fi
		set -- $( pin_try "$d" "$dns" 3 )
		if [ "${1:-0}" -ge 2 ]; then
			pin_put "$d" "$src" "$now" - "" "$dns" "the address from DNS works ($1/$2)"
			pin_worker del "$d"
			echo "$d: the address from DNS $dns works ($1/$2)"; return 0
		fi
		w="the address from DNS $dns answered ${1:-0}/${2:-3}"
		best=$( pin_search "$d" "$dns" )
	fi
	set -- $best
	if [ "$1" != - ]; then
		why="$w, $1 answered 3/3 ($2 ms)"
		pin_put "$d" "$src" "$now" "$1" "$now" "$dns" "$why"
		zap_log "working addresses: $d -> $1 ($why)"
		pin_worker del "$d"
		echo "$d: pinned to $1 - $why"
	elif [ -n "$ip" ]; then
		why="$w and no other address answered ($3 tried): left to DNS"
		pin_put "$d" "$src" "$now" - "" "$dns" "$why"
		pin_worker add "$d"
		zap_log "working addresses: $d unpinned ($why)"
		echo "$d: unpinned - $why"
	else
		why="$w, no other address of the service answered ($3 tried)"
		pin_put "$d" "$src" "$now" - "" "$dns" "$why"
		pin_worker add "$d"
		echo "$d: $why"
	fi
}

pin_dnsmasq()
{
	local p
	if [ -n "$DIAG_PIN_CALLS" ]; then echo "$1" >> "$DIAG_PIN_CALLS"; return 0; fi
	case "$1" in
		restart) pd_now > $PIN_RST; /etc/init.d/dnsmasq restart >/dev/null 2>&1 ;;
		hup) zap_log "working addresses: dnsmasq re-reads $PIN_HOSTS ($( grep -c . $PIN_HOSTS 2>/dev/null || echo 0 ) names)"
			for p in $( pidof dnsmasq ); do kill -HUP "$p" 2>/dev/null; done ;;
	esac
}

pin_taken()
{
	local d ip
	read -r ip d 2>/dev/null < $PIN_HOSTS || return 0
	resolve_plain "$d" 127.0.0.1 | grep -qx "$ip"
}

pin_apply()
{
	local hosts t
	pin_on && hosts=$( awk -F'|' '$4 != "" && $4 != "-" { print $4 " " $1 }' $PIN_LIST 2>/dev/null | sort )
	if [ -n "$hosts" ]; then
		if [ "$( cat $PIN_HOSTS 2>/dev/null )" != "$hosts" ]; then
			mkdir -p "$( dirname $PIN_HOSTS )"; echo "$hosts" > $PIN_HOSTS; chmod 644 $PIN_HOSTS; pin_dnsmasq hup
		elif [ -z "$DIAG_PIN_CALLS" ] && ! pin_taken; then
			t=$( cat $PIN_RST 2>/dev/null )
			[ $(( $( pd_now ) - ${t:-0} )) -ge 3600 ] 2>/dev/null && { pin_dnsmasq restart; zap_log "working addresses: dnsmasq did not answer the pinned addresses - restarted"; }
		fi
	elif [ -f $PIN_HOSTS ]; then
		rm -f $PIN_HOSTS; pin_dnsmasq hup
	fi
	return 0
}

pin_round()
{
	local d
	pin_lock || { echo "a round already runs: the router checks these names within a minute"; return 0; }
	pin_merge
	[ $# -gt 0 ] || set -- $( cut -d'|' -f1 $PIN_LIST 2>/dev/null )
	for d in "$@"; do [ -n "$( pin_line "$d" )" ] && pin_check "$d"; done
	pin_apply
	pin_unlock
}

pin_tick()
{
	local now due
	if ! pin_on; then pin_apply; return 0; fi
	[ -s $PIN_LIST ] || [ -s $PIN_NEW ] || { pin_apply; return 0; }
	pin_lock || { echo "working addresses: a round runs"; return 0; }
	pin_merge
	now=$( pd_now )
	due=$( awk -F'|' -v N="$now" -v E="$PIN_EVERY" '$3 + E <= N + 0 { print $1 }' $PIN_LIST 2>/dev/null )
	for d in $due; do pin_check "$d" > /dev/null; done
	pin_apply
	pin_unlock
	echo "working addresses: checked $( echo $due | wc -w )"
}

do_pin()
{
	local d
	case "$1" in
		status)
			if pin_on; then echo "pin|on"; else echo "pin|off"; fi
			if [ -s $PIN_HOSTS ] && pin_on; then
				if [ -z "$DIAG_PIN_CALLS" ] && ! pin_taken; then echo "dnsmasq|notaken"; else echo "dnsmasq|ok"; fi
			fi
			sed 's/^/dom|/' $PIN_LIST 2>/dev/null
			[ -s $PIN_NEW ] && cut -d'|' -f1,2 $PIN_NEW | awk -F'|' '!s[$1]++ { print "new|" $1 "|" $2 }'
			[ -d $PIN_LOCK ] && echo "busy|1"
			;;
		on)
			rm -f $PIN_OFF; pin_apply; apply_cron_task_skipcache; echo "working addresses: on" ;;
		off)
			mkdir -p "$( dirname $PIN_OFF )"; : > $PIN_OFF; pin_apply; apply_cron_task_skipcache; echo "working addresses: off" ;;
		add)
			pin_ok "$2" || { echo "ERROR: not a name that can be pinned (a host name; googlevideo servers are never pinned): $2"; return 2; }
			pin_note "$2" user
			apply_cron_task_skipcache
			pin_on && pin_round "$2"
			;;
		del)
			pin_ok "$2" || { echo "ERROR: not a name: $2"; return 2; }
			pin_lock || { echo "ERROR: a round runs, try again in a minute"; return 3; }
			grep -v "^$( pd_re "$2" )|" $PIN_LIST > $PIN_LIST.new 2>/dev/null; mv -f $PIN_LIST.new $PIN_LIST
			pin_apply; pin_unlock; apply_cron_task_skipcache
			echo "$2: removed"
			;;
		check)
			[ -z "$2" ] || pin_ok "$2" || { echo "ERROR: not a name: $2"; return 2; }
			pin_on || { echo "working addresses are off"; return 0; }
			pin_round $2
			;;
		*)
			echo "usage: diag.sh pin status|on|off|add <domain>|del <domain>|check [domain]"; return 2 ;;
	esac
	return 0
}

WATCH_HIST=/tmp/zapret2.d/watch.hist

do_watch()
{
	local ok=0 n=0 bad= prev again rejected old_rejected
	site_round $( watch_domains ) > "$WORK/w1"
	again=$( grep -vE '\|(OK|PROXY|REJECTED)$' "$WORK/w1" | cut -d'|' -f1 )
	if [ -n "$again" ]; then
		site_round $again > "$WORK/w2"
		awk -F'|' 'NR == FNR { v[$1] = $2; next } { print $1 "|" (($1 in v) ? v[$1] : $2) }' "$WORK/w2" "$WORK/w1" > "$WORK/w3" &&
			mv -f "$WORK/w3" "$WORK/w1"
	fi
	n=$( wc -l < "$WORK/w1" )
	ok=$( grep -cE '\|(OK|PROXY)$' "$WORK/w1" )
	bad=$( grep -vE '\|(OK|PROXY|REJECTED)$' "$WORK/w1" | tr '\n' ' ' )
	prev=$( sed 1d $WATCH_STATE 2>/dev/null | grep -vE '\|(OK|PROXY|REJECTED)$' | tr '\n' ' ' )
	rejected=$(grep -E '\|REJECTED$' "$WORK/w1" | cut -d'|' -f1 | tr '\n' ' ')
	old_rejected=$(grep -E '\|REJECTED$' "$WATCH_STATE" 2>/dev/null | cut -d'|' -f1 | tr '\n' ' ')
	if [ "$bad" != "$prev" ] || [ "$rejected" != "$old_rejected" ] || [ ! -f $WATCH_LOG ]; then
		mkdir -p "$( dirname $WATCH_LOG )"
		if [ -n "$bad$rejected" ]; then
			echo "$( date '+%Y-%m-%d %H:%M' ) $ok of $n open${bad:+; not opening: $bad}${rejected:+; HTTP 400 (unknown): $rejected}" >> $WATCH_LOG
		else
			echo "$( date '+%Y-%m-%d %H:%M' ) all $n sites open" >> $WATCH_LOG
		fi
		tail -n 200 $WATCH_LOG > $WATCH_LOG.new && mv -f $WATCH_LOG.new $WATCH_LOG
	fi
	{ echo "$( date +%s )|$ok|$n"; cat "$WORK/w1"; } > $WATCH_STATE.new && mv -f $WATCH_STATE.new $WATCH_STATE
	local hok=0 hn=0 d ip
	if [ -s $YT_NODES ]; then
		while read -r d ip; do
			set -- $( yt_hs "$d" "$ip" 3 )
			hok=$((hok + $1)); hn=$((hn + $2))
		done <<-EOF
		$( head -n 3 $YT_NODES )
		EOF
	fi
	{ awk -F'|' -v T=$(( $( date +%s ) - 7 * 86400 )) '$1 + 0 >= T' $WATCH_HIST 2>/dev/null; echo "$( date +%s )|$ok|$n|$hok|$hn"; } > $WATCH_HIST.new &&
		mv -f $WATCH_HIST.new $WATCH_HIST
	echo "$ok of $n open${bad:+; not opening: $bad}${rejected:+; HTTP 400 (unknown): $rejected}$( [ $hn -gt 0 ] && echo "; video servers $hok of $hn" )"
}

do_watch_set()
{
	local en=$1 sch=$2 doms=$3 d
	case "$en" in 0|1) ;; *) echo "ERROR: enable must be 0 or 1"; return 2 ;; esac
	echo "$sch" | grep -qE '^[0-9*/,-]+( [0-9*/,-]+){4}$' || { echo "ERROR: bad cron schedule: $sch"; return 2; }
	uci -q delete $ZAPRET_CFG_SEC.WATCH_DOMAINS
	if [ -n "$doms" ] && [ "$doms" != - ]; then
		[ $( echo "$doms" | tr ',' '\n' | wc -l ) -le 24 ] || { echo "ERROR: 24 domains at most"; return 2; }
		for d in $( echo "$doms" | tr ',' ' ' ); do
			valid_domain "$d" || { echo "ERROR: bad domain: $d"; return 2; }
		done
		uci set $ZAPRET_CFG_SEC.WATCH_DOMAINS="$doms"
	fi
	uci set $ZAPRET_CFG_SEC.WATCH_ENABLE="$en"
	uci set $ZAPRET_CFG_SEC.WATCH_SCHEDULE="$sch"
	uci commit $ZAPRET_CFG_NAME
	apply_cron_task_watch
	echo "saved"
}

do_watch_status()
{
	local sch
	sch=$( uci -q get $ZAPRET_CFG_SEC.WATCH_SCHEDULE )
	echo "#cfg|$( uci -q get $ZAPRET_CFG_SEC.WATCH_ENABLE || echo 0 )|${sch:-17 * * * *}|$( watch_domains | tr ' ' ',' )"
	[ -f $WATCH_STATE ] && sed 's/^/#state|/' $WATCH_STATE
	[ -f $WATCH_HIST ] && awk -F'|' '
		{ d = strftime("%Y-%m-%d", $1); if (!(d in c)) order[++k] = d
		  c[d]++; sn[d] = $3; if (c[d] == 1) smin[d] = $2 + 0; else if ($2 + 0 < smin[d]) smin[d] = $2 + 0
		  ho[d] += $4; hn[d] += $5
		  if ($5 > 0) { p = int($4 * 100 / $5); if (!hc[d]++) hmin[d] = p; else if (p < hmin[d]) hmin[d] = p } }
		END { for (i = 1; i <= k; i++) { d = order[i]; printf "#hist|%s|%d|%d|%d|%d|%d|%s\n", d, c[d], smin[d], sn[d], ho[d], hn[d], hc[d] ? hmin[d] : "-" } }' $WATCH_HIST
	[ -f $WATCH_LOG ] && tail -n 50 $WATCH_LOG
	return 0
}

case "$1" in
	health|sites|dns|youtube|tcp1620)
		if [ -z "$DIAG_KEPT" ]; then
			kf=$DIAG_LAST.$1
			{ DIAG_KEPT=1 "$0" "$@"; echo $? > "$kf.rc.$$"; } | tee "$kf.new.$$"
			rc=$( cat "$kf.rc.$$" 2>/dev/null ); rm -f "$kf.rc.$$"
			if grep -q '^### ' "$kf.new.$$" 2>/dev/null; then mv -f "$kf.new.$$" "$kf"; else rm -f "$kf.new.$$"; fi
			exit ${rc:-1}
		fi
		;;
esac

case "$1" in
	_ytfinalists) [ -n "$YT_DEADLINE" ] && yt_finalists ;;
	_ytsample)
		mkdir "$YT_RAM.lock" 2>/dev/null || { find "$YT_RAM.lock" -mmin +2 | grep -q . && rmdir "$YT_RAM.lock"; exit 0; }
		yt_sample
		rmdir "$YT_RAM.lock"
		;;
	monitor) network_monitor ;;
	devicehistory) device_history "$2" ;;
	ytdevices) yt_devices ;;
	ytquality) yt_quality ;;
	ytflows) yt_flows ;;
	ytlog) yt_log ;;
	ytload)
		dir=/tmp/zapret2.d/ytload
		mkdir -p "$dir"
		if [ "$2" = status ]; then cat "$dir/state" 2>/dev/null; exit 0; fi
		case "$2" in 1440|2160|pair|matrix) ;; *) exit 2 ;; esac
		if ! mkdir "$dir/lock" 2>/dev/null; then
			find "$dir/lock" -mmin +3 | grep -q . || exit 0
			rmdir "$dir/lock" && mkdir "$dir/lock" || exit 0
		fi
		echo running > "$dir/state"
		( yt_load "$2" > "$dir/new"; mv "$dir/new" "$dir/state"; rmdir "$dir/lock" ) </dev/null >/dev/null 2>&1 &
		;;
	health)
		do_health
		;;
	last)
		do_last "$2" || exit $?
		;;
	fix)
		do_fix "$2" || exit $?
		;;
	watch)
		do_watch
		;;
	youtube)
		do_youtube "$2" || exit $?
		;;
	ytauto)
		do_ytauto "$2" || exit $?
		;;
	gvn)
		case "$2" in
			clean) gvn_cleanup ;;
			remove) gvn_off ;;
			*) exit 1 ;;
		esac
		;;
	precheck)
		do_precheck "$2" "$3"
		;;
	fastfail)
		do_fastfail "$2" "$3" "$4" || exit $?
		;;
	litefp)
		[ "$(ff_method)" = auto ] || printf 'method=%s ' "$(ff_method)"
		echo "cache=$( pd_others $SC_MODES ) hide=$( sc_hide_mode ) self=$( ff_self && echo on || echo off ) hand=$( ff_self && [ -s $FF_HAND ] && sort $FF_HAND | tr '\n' ',' | sed 's/,$//' )"
		;;
	skipcache)
		do_skipcache "$2" "$3" "$4" || exit $?
		;;
	pairs)
		do_pairs "$2" || exit $?
		;;
	pin)
		do_pin "$2" "$3" || exit $?
		;;
	load)
		do_load
		;;
	tick)
		do_tick
		;;
	watch-set)
		do_watch_set "$2" "$3" "$4" || exit $?
		;;
	watch-status)
		do_watch_status
		;;
	_openjudge)
		[ "$DIAG_TEST" = 1 ] || exit 2
		sc_open_judge
		;;
	_ytips)
		[ "$DIAG_TEST" = 1 ] || exit 2
		yt_ips "$2"
		;;
	_hsites)
		[ "$DIAG_TEST" = 1 ] || exit 2
		health_sites
		;;
	_nfqbound)
		[ "$DIAG_TEST" = 1 ] || exit 2
		nfq_bound "$2" || exit 1
		;;
	verify-site)
		valid_domain "$2" || exit 2
		ip=$(first "$(resolve_plain "$2" 127.0.0.1)")
		if ! is_ipv4 "$ip"; then echo NODNS
		else probe "$2" "$ip" | cut -d'|' -f1; fi
		;;
	_probe)
		[ "$DIAG_TEST" = 1 ] || exit 2
		probe "$2" "$3"
		;;
	sites)
		list=$( domain_list "$2" ) || exit 2
		echo "### HTTPS check through the current zapret2 config ($(date))"
		echo
		case " $list " in
			*" t.me "*|*" telegram.org "*|*" web.telegram.org "*|*" telegram.me "*)
				echo "Telegram direct HTTPS from router (outside the LAN Relay path)"
				"$EXE_DIR/tg.sh" evidence
				echo ;;
		esac
		run_parallel site_job $list | sed 's/^  RESULT /  => /'
		summary
		d=$( awk -F'|' '$2 == "site" { print $1 }' $PIN_NEW 2>/dev/null | sort -u )
		if [ -n "$d" ]; then
			echo; echo "### working addresses"
			if pin_on; then pin_round $d; else echo "off: not looked for"; fi
		fi
		;;
	dns)
		list=$( domain_list "$2" ) || exit 2
		echo "### DNS check: the router DNS next to the encrypted resolvers ($(date))"
		echo
		do_dnsv $list > "$WORK/dnsv"
		dns_text "$WORK/dnsv"
		if is_gl; then
			( . "$EXE_DIR/dns-monitor.sh"; . "$EXE_DIR/gl-dns.sh"; gl_recommend "$WORK/dnsv" )
		fi
		;;
	dnsv)
		list=$( domain_list "$2" ) || exit 2
		do_dnsv $list
		;;
	tcp1620)
		echo "### TCP 16-20 check, test list: hyperion-cs/dpi-checkers ($(date))"
		if [ ! -s "$SUITE_CACHE" ] || [ -n "$( find "$SUITE_CACHE" -mmin +1440 2>/dev/null )" ]; then
			curl -s --max-time 15 "$SUITE_URL" -o "$SUITE_CACHE.new" 2>/dev/null &&
				jsonfilter -i "$SUITE_CACHE.new" -e '@[0].host' >/dev/null 2>&1 &&
				mv -f "$SUITE_CACHE.new" "$SUITE_CACHE"
			rm -f "$SUITE_CACHE.new"
		fi
		items=
		if [ -s "$SUITE_CACHE" ]; then
			i=0
			while :; do
				host=$( jsonfilter -i "$SUITE_CACHE" -e "@[$i].host" 2>/dev/null )
				[ -z "$host" ] && break
				id=$( jsonfilter -i "$SUITE_CACHE" -e "@[$i].id" 2>/dev/null )
				prov=$( jsonfilter -i "$SUITE_CACHE" -e "@[$i].provider" 2>/dev/null | tr ' |' '__' )
				valid_domain "$host" && items="$items $id|$prov|$host"
				i=$((i+1))
			done
		fi
		if [ -z "$items" ]; then
			echo "NOTE: test list not available, using a short built-in list"
			items=$( echo "$SUITE_FALLBACK" | tr '\n' ' ' )
		fi
		echo
		head -c 65536 /dev/urandom > "$WORK/body"
		run_parallel tcp1620_job $items
		echo
		echo "===== summary ====="
		awk '{print $2}' "$WORK/tcp.res" 2>/dev/null | sort | uniq -c | awk '{ printf "  %-9s %s\n", $2, $1 }'
		echo "  DETECTED = the connection froze after 16-20 KB: TSPU limit on that hosting range."
		echo "  'possible' usually means the server itself rejects a 64 KB POST."
		;;
	*)
		echo "usage: diag.sh sites|dns|dnsv [domain,...] | tcp1620 | health | fix <id> | watch | watch-set <0|1> <cron> <domains|-> | watch-status"
		exit 2
		;;
esac
exit 0
