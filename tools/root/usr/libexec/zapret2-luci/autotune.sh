#!/bin/sh

EXE_DIR=$(cd "$(dirname "$0")" 2>/dev/null || exit 1; pwd)
[ -f "$EXE_DIR/comfunc.sh" ] || { echo "ERROR: file $EXE_DIR/comfunc.sh not found!"; exit 1; }
. $EXE_DIR/comfunc.sh

AT_DIR=/tmp/zapret2.d/autotune
AT_LOG=/tmp/zapret2.d/autotune.log
AT_RES=/tmp/zapret2.d/autotune.res
AT_PID=/tmp/zapret2.d/autotune.pid
AT_WD=/tmp/zapret2.d/autotune.wd.pid
AT_PAGE_F=/tmp/zapret2.d/autotune.page
AT_KEEP=/tmp/zapret2.d/at
AT_STAGE=$AT_DIR/stage
AT_ORIG=$AT_DIR/config.orig
BC_SCRIPT="${BLOCKCHECK2:-$ZAPRET_BASE/blockcheck2.sh}"
TOPN=6
AT_TMO=${AUTOTUNE_TMO:-8}
AT_TMO_CDN=${AUTOTUNE_TMO_CDN:-10}
AT_TMO_SCAN=${AUTOTUNE_TMO_SCAN:-2}
AT_INIT=${AUTOTUNE_INIT:-2}
AT_READY=${AUTOTUNE_READY:-90}
AT_GID=${AUTOTUNE_GID:-47001}
AT_STALL=${AUTOTUNE_STALL:-3}
VOICEPROBE=${AUTOTUNE_VOICEPROBE:-/usr/share/zapret2-luci/voiceprobe.uc}
VOICE_DST=${AUTOTUNE_VOICE_DST:-19294,19305,50001,50003}
VOICE_WAIT=${AUTOTUNE_VOICE_WAIT:-2000}
VOICE_N=3
VOICE_FALLBACK="35.217.38.111 finland
104.29.148.98 warsaw
104.29.155.216 stockholm"
UDPD="{ 443, $( echo "$VOICE_UDP" | sed 's/,/, /g' ) }"
TCPD="{ 443, $( echo "$VOICE_TCP" | sed 's/,/, /g' ) }"
VTLS_SNI=${AUTOTUNE_VTLS_SNI:-c-ams20-20d36bc4.discord.media}

die() { echo "ERROR: $*"; exit 2; }

at_page()
{
	[ -s $AT_PAGE_F ] && { cat $AT_PAGE_F; return; }
	if head -n 1 $AT_LOG 2>/dev/null | grep -q 'source=catalog'; then echo catalog; else echo autotune; fi
}

keep_page()
{
	local pg
	pg=$( at_page )
	[ -f $AT_LOG ] && cp -f $AT_LOG $AT_KEEP.$pg.log
	[ -f $AT_RES ] && cp -f $AT_RES $AT_KEEP.$pg.res
	return 0
}

running()
{
	at_running
}

in_range() { case "$1" in ''|*[!0-9]*) return 1 ;; esac; [ "$1" -ge "$2" ] && [ "$1" -le "$3" ]; }

valid_domains()
{
	local d n=0
	[ "$1" = "-" ] && return 0
	for d in $( echo "$1" | tr ',' ' ' ); do
		n=$((n+1))
		echo "$d" | grep -qE '^[A-Za-z0-9]([A-Za-z0-9-]{0,62}\.)+([A-Za-z]{2,63}|xn--[A-Za-z0-9-]{1,59})$' || return 1
	done
	[ $n -ge 1 ] && [ $n -le 24 ]
}

valid_strategy()
{
	echo "$1" | grep -qE '^--[A-Za-z0-9 _.,:=+/<>@%#~!-]*$'
}

opt_tool()
{
	# A fresh installation has only general TLS. Test a separate Google
	# profile in memory and persist it only when its strategy is applied.
	local gf= gl="$ZAPRET_BASE/ipset/zapret-hosts-google.txt"
	if [ "$2" = google ]; then
		gf="--name=google_tls --filter-tcp=443 --filter-l7=tls"
		if grep -qE '^[[:space:]]*[^#[:space:]]' "$gl" 2>/dev/null; then
			gf="$gf --hostlist=$gl"
		else
			gf="$gf --hostlist-domains=youtube.com,youtu.be,ytimg.com,ggpht.com,googlevideo.com,youtubei.googleapis.com,youtube.googleapis.com"
		fi
		gf="$gf --hostlist-exclude=$ZAPRET_BASE/ipset/zapret-hosts-user-exclude.txt"
	fi
	opt_fold | awk -v GF="$gf" -v MODE="$1" -v WANT="$2" -v STRAT="$3" -v VF="$VOICE_FILTERS" -v VTF="$VTLS_FILTERS" "$OPT_AWK"'
	function bare(x,   m, t, i, r) { m = split(x, t, " "); r = ""; for (i = 1; i <= m; i++) if (!opt_action(t[i])) r = r (r == "" ? "" : " ") t[i]; return r (r == "" ? "" : " ") "--lua-desync=pass" }
	function bare_all(skip,   k) { if (!BARE) return; for (k = 1; k <= NP; k++) if (k != skip && PROF[k] != "") PROF[k] = bare(PROF[k]) }
	BEGIN { NOMARK = (ENVIRON["OPT_NOMARK"] == "1"); BARE = (ENVIRON["OPT_BARE"] == "1") }
	END {
		opt_parse(OPT_TEXT)
		if (MODE == "check-order") {
			rg = opt_find("google")
			for (k=1; k<rg; k++) {
				if (opt_classify(PROF[k]) != "tls" || MK || INC) continue
				# A restricted rule may be disjoint. Only flag unconditional TLS on 443.
				if (PROF[k] ~ /--(hostlist|ipset|filter-(l3|ssid|network|port|iface))/) continue
				if (PROF[k] ~ /--filter-tcp=/ && PROF[k] !~ /--filter-tcp=443( |$)/) continue
				if (PROF[k] ~ /--filter-l7=/ && PROF[k] !~ /--filter-l7=tls( |$)/) continue
				print k
				exit 0
			}
			exit 0
		}
		if (MODE == "list") {
			rt = opt_find("tls"); rg = opt_find("google"); rq = opt_find("quic"); rv = opt_find("voice"); rw = opt_find("vtls")
			for (k = 1; k <= NP; k++) {
				c = opt_classify(PROF[k]); if (c == "" || (c == "voice" && k != rv) || (c == "vtls" && k != rw)) continue
				role = (k == rt) ? "tls" : ((k == rg) ? "google" : ((k == rq) ? "quic" : ((k == rv) ? "voice" : ((k == rw) ? "vtls" : "-"))))
				m = split(PROF[k], t, " "); sm = ""
				for (i = 1; i <= m; i++) if (opt_filter(t[i])) sm = sm (sm == "" ? "" : " ") t[i]
				print "p" k "|" (c == "google" ? "tls" : c) "|" role "|" substr(sm, 1, 160)
			}
			exit 0
		}
		if (WANT ~ /^p[0-9]+$/) { target = substr(WANT, 2) + 0; if (target < 1 || target > NP || opt_classify(PROF[target]) == "") exit 3 }
		else target = opt_find(WANT)
		if (!target && (WANT == "voice" || WANT == "vtls" || (WANT == "google" && opt_find("tls")))) {
			if (WANT == "google") VF = GF
			if (WANT == "vtls") VF = VTF
			if (MODE == "kind") { print WANT; exit 0 }
			if (MODE == "actions") { print ""; exit 0 }
			if (MODE == "split") { print GLOB; print VF; exit 0 }
			bare_all(0)
			if (GLOB != "") print GLOB
			print VF " " STRAT (NP > 1 || PROF[1] != "" ? " --new" : "")
			for (k = 1; k <= NP; k++) print PROF[k] (SEP[k] != "" ? " " SEP[k] : "")
			exit 0
		}
		if (!target) exit 3
		if (MODE == "kind") { c = opt_classify(PROF[target]); print (c == "google" ? "tls" : c); exit 0 }
		m = split(PROF[target], t, " ")
		keep = ""; act = ""
		for (i = 1; i <= m; i++) {
			if (opt_action(t[i])) { act = act (act == "" ? "" : " ") t[i]; continue }
			if (NOMARK && t[i] ~ /^--filter-mark=/) continue
			keep = keep (keep == "" ? "" : " ") t[i]
		}
		if (MODE == "split") {
			print GLOB
			print keep
			exit 0
		}
		if (MODE == "actions") { print act; exit 0 }
		bare_all(target)
		PROF[target] = keep (keep == "" ? "" : " ") STRAT
		if (GLOB != "") print GLOB
		for (k = 1; k <= NP; k++) print PROF[k] (SEP[k] != "" ? " " SEP[k] : "")
	}'
}

current_opt()
{
	if [ "$1" = "config" ]; then
		cfg_file_get_param "${2:-$ZAPRET_CONFIG}" NFQWS2_OPT
	else
		uci -q get "$ZAPRET_CFG_SEC.NFQWS2_OPT"
	fi
}

stage() { echo "$*" > $AT_STAGE; echo "### $(date '+%H:%M:%S') $*"; }

to_ms() { echo "$1" | awk '{ printf "%d", $1 * 1000 }'; }

probe()
{
	local out rc code t size sp opts cb
	if [ -n "$AUTOTUNE_PROBE" ]; then
		$AUTOTUNE_PROBE "$1" "$2" "$3"
		return
	fi
	[ "$2" = voice ] && { probe_voice "$1" "$3"; return; }
	[ "$2" = vtls ] && { probe_vtls "$1" "$3" $AT_TMO; return; }
	case "$2" in quic) opts="--http3-only"; cb=$CURLQ ;; *) opts="$TLSOPT"; cb=$CURLT ;; esac
	case "$1" in
		cdn:*)
			out=$( "$cb" -4 -s -o /dev/null $opts $AUTOTUNE_CURL_OPT --local-port "$3" --max-time $AT_TMO_CDN --speed-limit 1 --speed-time $AT_STALL -A "$UA" \
				-w '%{http_code} %{time_total} %{size_download} %{speed_download}' "https://${1#cdn:}" 2>/dev/null )
			rc=$?
			read -r code t size sp <<-EOF
			$out
			EOF
			if [ "$code" = 429 ]; then echo "limited http=429"
			elif [ $rc = 0 ] && [ "${code#2}" != "$code" ] && [ "${size%%.*}" -gt 0 ]; then
				echo "ok $( to_ms "$t" ) ${sp%%.*}"
			elif [ -n "$code" ] && [ "$code" != "000" ]; then
				echo "stall ${size%%.*}"
			else
				echo "fail"
			fi
			return
			;;
	esac
	out=$( "$cb" -4 -s -o /dev/null $opts $AUTOTUNE_CURL_OPT --local-port "$3" --max-time $AT_TMO --speed-limit 1 --speed-time $AT_STALL -A "$UA" \
		-w '%{http_code} %{time_total} %{size_download}' "https://$1/" 2>/dev/null )
	rc=$?
	read -r code t size <<-EOF
	$out
	EOF
	size=${size%%.*}; [ -n "$size" ] || size=0
	case "$code" in 429) echo "limited http=429"; return ;; 4??|5??) echo "fail http=$code"; return ;; esac
	if [ -z "$code" ] || [ "$code" = "000" ]; then
		echo "fail"
	elif [ $rc = 0 ] && { [ "$size" -gt 0 ] || [ "$code" = 204 ] || [ "$code" = 205 ] || [ "$code" -ge 300 ]; }; then
		echo "ok $( to_ms "$t" )"
	else
		echo "stall $size"
	fi
}

probe_scan()
{
	local out code t opts cb
	if [ -n "$AUTOTUNE_PROBE" ]; then
		$AUTOTUNE_PROBE "$1" "$2" "$3" scan
		return
	fi
	[ "$2" = voice ] && { probe_voice "$1" "$3"; return; }
	[ "$2" = vtls ] && { probe_vtls "$1" "$3" $AT_TMO_SCAN; return; }
	case "$2" in quic) opts="--http3-only"; cb=$CURLQ ;; *) opts="$TLSOPT"; cb=$CURLT ;; esac
	out=$( "$cb" -4 -s -I -o /dev/null $opts $AUTOTUNE_CURL_OPT --local-port "$3" --max-time $AT_TMO_SCAN -A "$UA" \
		-w '%{http_code} %{time_total}' "https://$1/" 2>/dev/null )
	read -r code t <<-EOF
	$out
	EOF
	case "$code" in 429) echo "limited http=429"; return ;; 4??|5??) echo "fail http=$code"; return ;; esac
	if [ -n "$code" ] && [ "$code" != "000" ]; then
		echo "ok $( to_ms "$t" )"
	else
		echo "fail"
	fi
}

probe_voice()
{
	local lo hi lp out k f
	lp=0
	if [ -n "$2" ]; then
		lo=${2%-*}; hi=${2#*-}
		f=$AT_DIR/vport.$lo
		k=0; while ! mkdir $f.lk 2>/dev/null && [ $k -lt 300 ]; do k=$(( k + 1 )); done
		k=$( cat $f 2>/dev/null ); case "$k" in ''|*[!0-9]*) k=$(( ${RANDOM:-$$} % ( hi - lo + 1 ) )) ;; esac
		k=$(( ( k + 1 ) % ( hi - lo + 1 ) ))
		echo $k > $f 2>/dev/null
		rmdir $f.lk 2>/dev/null
		lp=$(( lo + k ))
	fi
	out=$( ucode "$VOICEPROBE" "$1" "$VOICE_DST" $lp $VOICE_WAIT 1 2>/dev/null | head -n 1 )
	case "$out" in
		"ok "*) set -- $out; echo "ok $2" ;;
		*) echo "fail" ;;
	esac
}

probe_vtls()
{
	local ip=${1%:*} port=${1##*:} out rc lp= sni=${4:-$VTLS_SNI}
	[ -n "$2" ] && lp="--local-port $2"
	out=$( "${CURLT:-curl}" -4 -s -k --http1.1 -o - $TLSOPT $AUTOTUNE_CURL_OPT $lp --max-time ${3:-$AT_TMO} --speed-limit 1 --speed-time 1 \
		--resolve "$sni:$port:$ip" -A "$UA" -H 'Connection: Upgrade' -H 'Upgrade: websocket' -H 'Sec-WebSocket-Version: 13' \
		-H 'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==' -w '\n#vt %{http_code} %{time_appconnect} %{time_total}' "https://$sni:$port/?v=8" 2>/dev/null )
	rc=$?
	set -- $( printf '%s\n' "$out" | sed -n 's/^.*#vt //p' | tail -n 1 )
	case "$out" in
		*'"op":8'*) [ "$1" = 101 ] && { echo "ok $( to_ms "${2:-0}" )"; return; } ;;
	esac
	echo "fail rc=$rc code=${1:-000} t=${3:-0}"
}

VTLS_CTL=${AUTOTUNE_VTLS_CTL:-ya.ru}
vtls_control()
{
	local d r ok= bad=
	for d in $( echo "$1" | tr ',' ' ' ); do
		r=$( probe_vtls "$d" "" 4 "$VTLS_CTL" )
		case "$r" in
			ok*) ok="$ok${ok:+,}$d" ;;
			*) bad="$bad $d (${r#fail })" ;;
		esac
	done
	[ -n "$bad" ] && echo "NOTE: vtls: no answer of the voice gateway even under the name $VTLS_CTL, left out:$bad" >&2
	[ -n "$ok" ] && echo "voice gateway answers under $VTLS_CTL: $ok" >&2
	echo "$ok"
}

voice_regions()
{
	local l
	l=$( curl -4 -s --max-time 8 $AUTOTUNE_CURL_OPT https://latency.discord.media/rtc 2>/dev/null |
		sed 's/},{/}\n{/g' | sed -n 's/.*"region": *"\([a-z0-9-]*\)".*"ips": *\[ *"\([0-9.]*\)".*/\2 \1/p' )
	[ -n "$l" ] || { echo "NOTE: latency.discord.media did not answer: the voice servers of 2026-11-18" >&2; l=$VOICE_FALLBACK; }
	echo "$l"
}

voice_targets()
{
	local l
	if [ -n "$AUTOTUNE_VOICE_TARGETS" ]; then
		l=$( echo "$AUTOTUNE_VOICE_TARGETS" | tr ',' '\n' | awk 'NF { print $1, "test" }' )
	else
		l=$( voice_regions | head -n $VOICE_N )
	fi
	echo "voice servers: $( echo "$l" | awk '{ printf "%s%s %s", (NR > 1 ? ", " : ""), $2, $1 }' )" >&2
	echo "$l" | awk 'NF { printf "%s%s=%s", (n++ ? "," : "#vsrv|voice|"), $1, $2 } END { if (n) print "" }' >> $AT_DIR/vsrv 2>/dev/null
	echo "$l" | awk '{ printf "%s%s", (NR > 1 ? "," : ""), $1 }'
}

vtls_targets()
{
	local l ip r t ok= n=0 ports
	if [ -n "$AUTOTUNE_VTLS_TARGETS" ]; then
		l=$AUTOTUNE_VTLS_TARGETS
	else
		while read -r ip r; do
			[ -n "$ip" ] || continue
			t=$( curl -4 -s -o /dev/null --connect-timeout 2 --max-time 3 -w '%{time_connect}' "http://$ip:2053/" 2>/dev/null )
			[ -n "$( echo "$t" | tr -d '0.' )" ] || continue
			ok="$ok $ip/$r"; n=$(( n + 1 ))
			[ $n -ge $VOICE_N ] && break
		done <<-EOF
		$( voice_regions )
		EOF
		[ -n "$ok" ] || return 0
		ports=$( echo "$VOICE_TCP" | tr ',' ' ' )
		l=$( echo "$ok" | awk -v P="$ports" '{ n = split(P, p, " "); for (j = 1; j <= n; j++) { s = $((j - 1) % NF + 1); sub(/\/.*/, "", s); printf "%s%s:%s", (j > 1 ? "," : ""), s, p[j] } }' )
		echo "voice gateway servers (TCP): $( echo "$ok" | sed 's#\([^ ]*\)/\([^ ]*\)#\2 \1#g; s/^ //' )" >&2
	fi
	echo "voice gateway (TLS as $VTLS_SNI): $l" >&2
	echo "$l" | tr ',' '\n' | awk -v OK="$ok" 'BEGIN { n = split(OK, a, " "); for (i = 1; i <= n; i++) { split(a[i], b, "/"); r[b[1]] = b[2] } }
		NF { ip = $0; sub(/:.*/, "", ip); printf "%s%s=%s", (k++ ? "," : "#vsrv|vtls|"), $0, ((ip in r) ? r[ip] : "test") } END { if (k) print "" }' >> $AT_DIR/vsrv 2>/dev/null
	echo "$l"
}

voice_ok() { [ -f "$VOICEPROBE" ] && ucode -l socket -e 'exit(0)' >/dev/null 2>&1; }

curl_has_tls13()
{
	! curl -V 2>/dev/null | head -n 1 | grep -q 'mbedTLS/2\.'
}

CURLT=curl
CURLQ=curl
curl_has_http3()
{
	[ -n "$AUTOTUNE_PROBE" ] && return 0
	CURLQ=$( curl_h3 )
	[ -n "$CURLQ" ]
}

builtin_candidates()
{
	case "$1" in
		tls|google)
			echo "--payload=tls_client_hello --lua-desync=multidisorder:pos=1,midsld"
			echo "--payload=tls_client_hello --lua-desync=fake:blob=fake_default_tls:tcp_md5 --lua-desync=multidisorder:pos=1,midsld"
			echo "--payload=tls_client_hello --lua-desync=hostfakesplit:host=google.com:midhost=midsld:tcp_ack=-66000:tcp_ts_up:tls_mod=rnd,dupsid:badsum"
			echo "--payload=tls_client_hello --lua-desync=fakedsplit:pos=midsld:tcp_md5"
			;;
		quic)
			echo "--payload=quic_initial --lua-desync=fake:blob=fake_default_quic:repeats=11"
			echo "--payload=quic_initial --lua-desync=fake:blob=fake_default_quic:repeats=6"
			echo "--payload=quic_initial --lua-desync=udplen:increment=2"
			;;
		vtls)
			echo "--out-range=-d8 --lua-desync=fake:blob=tls_clienthello_www_google_com:repeats=8:tcp_ts=-600000 --lua-desync=multisplit:pos=2:seqovl=681:seqovl_pattern=tls_clienthello_www_google_com:repeats=8:tcp_ts=-600000"
			echo "--payload=tls_client_hello --lua-desync=fake:blob=tls_clienthello_www_google_com:tcp_ts=-600000:repeats=8 --lua-desync=multisplit:pos=1:seqovl=681:seqovl_pattern=tls_clienthello_www_google_com"
			echo "--payload=tls_client_hello --lua-desync=fake:blob=tls_clienthello_www_google_com:tcp_md5:repeats=6 --lua-desync=multisplit:pos=1:seqovl=681:seqovl_pattern=tls_clienthello_www_google_com"
			echo "--payload=tls_client_hello --lua-desync=multisplit:pos=1:seqovl=681:seqovl_pattern=tls_clienthello_www_google_com"
			echo "--payload=tls_client_hello --lua-desync=multisplit:pos=1,midsld"
			echo "--payload=tls_client_hello --lua-desync=multisplit:pos=10:seqovl=1"
			echo "--payload=tls_client_hello --lua-desync=fakedsplit:pos=midsld:tcp_md5"
			echo "--payload=tls_client_hello --lua-desync=rst:tcp_md5 --lua-desync=multisplit:pos=1,midsld"
			echo "--payload=tls_client_hello --lua-desync=fake:blob=fake_default_tls:tls_mod=rnd,dupsid,sni=www.google.com:tcp_ts=-600000:repeats=6 --lua-desync=multisplit:pos=1,midsld"
			echo "--payload=tls_client_hello --lua-desync=fake:blob=fake_default_tls:tls_mod=rnd,dupsid,sni=www.google.com:tcp_seq=-10000:repeats=11 --lua-desync=multidisorder:pos=1,midsld"
			echo "--payload=tls_client_hello --lua-desync=fake:blob=fake_default_tls:badsum:repeats=6 --lua-desync=multisplit:pos=1,midsld"
			echo "--payload=tls_client_hello --lua-desync=fake:blob=fake_default_tls:ip_autottl=-2,3-20:repeats=6 --lua-desync=multisplit:pos=2"
			echo "--payload=tls_client_hello --lua-desync=hostfakesplit:host=www.google.com:tcp_ts=-600000:repeats=4"
			echo "--payload=tls_client_hello --lua-desync=fakeddisorder:pos=midsld:tcp_md5"
			echo "--payload=tls_client_hello --lua-desync=multidisorder:pos=1,midsld"
			;;
		voice)
			echo "--payload=discord_ip_discovery,stun --lua-desync=fake:blob=0x000100002112a4426a6b6c6d6e6f707172737475:repeats=6"
			echo "--payload=discord_ip_discovery,stun --lua-desync=fake:blob=0x00000000000000000000000000000000:repeats=6"
			echo "--payload=discord_ip_discovery,stun --lua-desync=fake:blob=fake_default_quic:repeats=6"
			echo "--payload=discord_ip_discovery,stun --lua-desync=fake:blob=0x000100002112a4426a6b6c6d6e6f707172737475:repeats=11"
			;;
	esac
}

CATALOG="${AUTOTUNE_CATALOG:-/usr/share/zapret2-luci/strategies.txt}"

catalog_candidates()
{
	local files=
	case "$3" in all|plugin) [ -f "$CATALOG" ] && files="$CATALOG" ;; esac
	case "$3" in all|ext) files="$files $( ext_catalog )" ;; esac
	[ -n "$files" ] || return 0
	awk -F'|' -v K="$1" -v L="$2" -v P="$CATALOG" '
		BEGIN { lim = (L == "quick") ? 1 : ((L == "standard") ? 3 : 1000000) }
		/^[[:blank:]]*#/ || NF < 3 { next }
		$1 == K {
			g = FILENAME "|" $2
			if (!(g in cnt)) { cnt[g] = 0; grp[++ng] = g }
			if (cnt[g] >= lim) next
			line[g, ++cnt[g]] = ((FILENAME == P || $4 == "") ? "catalog" : $4) "|" $3
			if (cnt[g] > maxc) maxc = cnt[g]
		}
		END { for (r = 1; r <= maxc; r++) for (i = 1; i <= ng; i++) if (r <= cnt[grp[i]]) print line[grp[i], r] }
	' $files
}

cat_of()
{
	catalog_candidates "$@"
	[ "$1" = vtls ] && catalog_candidates tls "$2" "$3"
}

bc_candidates()
{
	local f
	f=${AUTOTUNE_BC_LIST:-$( bc_list )}
	if [ ! -s "$f" ]; then
		echo "NOTE: the blockcheck2 strategy list cannot be made ($BC_SCRIPT)" >&2
		return 0
	fi
	awk -F'|' -v K="$1" -v L="$2" '
		BEGIN { lim = (L == "quick") ? 1 : ((L == "standard") ? 5 : 1000000) }
		$1 == K {
			s = substr($0, length($1) + 2); n = split(s, w, " "); t = ""
			for (i = 1; i <= n; i++) if (w[i] ~ /^--lua-desync=/) { x = substr(w[i], 14); sub(/:.*/, "", x); t = t "+" x }
			if (!(t in cnt)) { cnt[t] = 0; grp[++ng] = t }
			if (cnt[t] >= lim) next
			line[t, ++cnt[t]] = "blockcheck|" s
			if (cnt[t] > maxc) maxc = cnt[t]
		}
		END { for (r = 1; r <= maxc; r++) for (i = 1; i <= ng; i++) if (r <= cnt[grp[i]]) print line[grp[i], r] }' "$f"
}

baseline_actions()
{
	case "$1" in
		quic)  echo "--payload=quic_initial --lua-desync=pass" ;;
		voice) echo "--payload=discord_ip_discovery,stun --lua-desync=pass" ;;
		*)     echo "--payload=tls_client_hello --lua-desync=pass" ;;
	esac
}

bc_strategies()
{
	local log=$1 dom=$2 test=$3
	bc_summary_lines "$log" |
		grep -F "$test ipv4 $dom : " | grep -vE ': (.* )?(not working|working without bypass|test aborted)' |
		sed 's/^.* : [^ ]*nfqws2 //' | awk '!seen[$0]++' | head -n $TOPN
}

NFT_T=zapret2_autotune
AT_QBASE=${AUTOTUNE_QBASE:-41000}
AT_PBASE=${AUTOTUNE_PBASE:-42000}
TM=${AUTOTUNE_TEST_MARK:-0x08000000}
LCT=${AUTOTUNE_LOCAL_CT:-0x08000000}
BGID=${AUTOTUNE_BGID:-47002}
LCB=${AUTOTUNE_BROWSER_CT:-0x04000000}

slot_ports() { local a=$(( AT_PBASE + ( $1 % 200 ) * 100 )); echo "$a-$(( a + 99 ))"; }

nft_down() { nft delete table inet $NFT_T 2>/dev/null; return 0; }

nft_up()
{
	local n q r
	nft_down
	nft add table inet $NFT_T || return 1
	nft "add chain inet $NFT_T out { type filter hook postrouting priority 99; }"
	nft "add chain inet $NFT_T in { type filter hook prerouting priority -103; }"
	nft "add chain inet $NFT_T predefrag { type filter hook output priority -403; }"
	nft "add chain inet $NFT_T local { type filter hook output priority -150; }"
	nft "add rule inet $NFT_T predefrag mark and $TM != 0 notrack"
	for n in bloc bout bin; do nft "add chain inet $NFT_T $n"; done
	nft "add rule inet $NFT_T local jump bloc"
	nft "add rule inet $NFT_T out jump bout"
	nft "add rule inet $NFT_T in jump bin"
	for n in "$@"; do
		q=$(( AT_QBASE + n )); r=$( slot_ports $n )
		nft "add rule inet $NFT_T local ${SKG}tcp sport $r tcp dport $TCPD ct mark set ct mark or $LCT" || return 1
		nft "add rule inet $NFT_T local ${SKG}udp sport $r udp dport $UDPD ct mark set ct mark or $LCT" || return 1
		nft "add rule inet $NFT_T out tcp sport $r tcp dport $TCPD ct mark and $LCT != 0 mark and $TM == 0 ct original packets 1-$PTO meta mark set meta mark or $DM queue num $q bypass" || return 1
		nft "add rule inet $NFT_T out udp sport $r udp dport $UDPD ct mark and $LCT != 0 mark and $TM == 0 ct original packets 1-$PUO meta mark set meta mark or $DM queue num $q bypass" || return 1
		nft "add rule inet $NFT_T in tcp dport $r tcp sport $TCPD ct mark and $LCT != 0 ct reply packets 1-$PTI meta mark set meta mark or $DM queue num $q bypass" || return 1
		nft "add rule inet $NFT_T in udp dport $r udp sport $UDPD ct mark and $LCT != 0 ct reply packets 1-$PUI meta mark set meta mark or $DM queue num $q bypass" || return 1
	done
}

sweep_orphans()
{
	local d c n bc=0
	[ -f /tmp/zapret2.d/blockcheck.pid ] && kill -0 "$( cat /tmp/zapret2.d/blockcheck.pid 2>/dev/null )" 2>/dev/null && bc=1
	for d in /proc/[0-9]*; do
		n=${d#/proc/}
		[ "$n" = "$$" ] && continue
		c=$( tr "\000" " " 2>/dev/null < $d/cmdline ) || continue
		case "$c" in
			*nfq2/nfqws2\ *--fwmark=$TM\ *)
				kill -KILL $n 2>/dev/null && echo "removed a leftover test nfqws2 ($n)" ;;
			*nfq2/nfqws2\ --uid\ *|*/blockcheck2.sh*)
				[ $bc = 0 ] && kill -KILL $n 2>/dev/null && echo "removed a leftover blockcheck2 process ($n)" ;;
		esac
	done
	return 0
}

wait_queue()
{
	local q=$1 pf=$2 end a b i=0
	[ -r /proc/net/netfilter/nfnetlink_queue ] || { sleep $AT_INIT; return 0; }
	end=$(( $( date +%s ) + AT_READY ))
	while :; do
		while read -r a b; do [ "$a" = "$q" ] && return 0; done < /proc/net/netfilter/nfnetlink_queue
		i=$((i + 1))
		if [ $i -ge 200 ]; then
			i=0
			kill -0 "$( cat $pf 2>/dev/null )" 2>/dev/null || return 1
			[ $( date +%s ) -ge $end ] && return 1
		fi
	done
}

stop_instances()
{
	local f p
	for f in $AT_DIR/nfq.*.pid; do
		[ -f "$f" ] || continue
		p=$( cat "$f" 2>/dev/null )
		[ -n "$p" ] && kill "$p" 2>/dev/null
		rm -f "$f"
	done
}

measure_one()
{
	local n=$1 kind=$2 domains=$3 rep=$4 ports d
	ports=$( slot_ports $n )
	: > $AT_DIR/probe.$n.tmp
	for d in $( echo "$domains" | tr ',' ' ' ); do
		(
			i=0
			while [ $i -lt $rep ]; do
				i=$((i + 1))
				echo "$d $( probe "$d" "$kind" "$ports" )" >> $AT_DIR/probe.$n.tmp
			done
		) &
	done
	wait
	mv -f $AT_DIR/probe.$n.tmp $AT_DIR/probe.$n
}

first_domain()
{
	local line p doms excl d pass
	line=$( awk -F'|' -v N=$1 '$1 == N' $AT_DIR/queue )
	p=$( echo "$line" | cut -d'|' -f2 ); doms=$( echo "$line" | cut -d'|' -f4 )
	excl=$( awk -F'|' -v P="$p" '$1 == P { print $2 }' $AT_DIR/excl 2>/dev/null )
	for pass in 1 2; do
		for d in $( echo "$doms" | tr ',' ' ' ); do
			case "$d" in cdn:*) continue ;; esac
			case " $excl " in *" $d "*) continue ;; esac
			[ $pass = 1 ] && grep -qxF "$p|$d" $AT_DIR/hard 2>/dev/null && continue
			echo "$d"
			return 0
		done
	done
	return 1
}

all_open_note()
{
	local line p st
	line=$( awk -F'|' -v N=$1 '$1 == N' $AT_DIR/queue )
	p=$( echo "$line" | cut -d'|' -f2 ); st=$( echo "$line" | cut -d'|' -f6- )
	awk -F'|' -v P="$p" -v S="$st" '$1 == "#sites" && $2 == P && $4 > 0 && $3 == $4 {
		t = $5; for (i = 6; i <= NF; i++) t = t "|" $i; if (t == S) { print "  ** all " $4 " domains opened: " S; exit } }' $AT_RES
}

screen_measure()
{
	local c=$1 src first
	src=$( awk -F'|' -v N=$c '$1 == N { print $5 }' $AT_DIR/queue )
	first=$( first_domain $c )
	SCREENED=
	if [ "$src" != current ] && [ -n "$first" ]; then
		ONLY_DOM=$first
		run_batch "screening on $first, then on all domains" "$rep" $c
		ONLY_DOM=
		[ "$SCREENED" = pass ] || return 0
	else
		run_batch "on all domains" "$rep" $c || return 1
	fi
	all_open_note $c
}

CONFIRM=${AUTOTUNE_CONFIRM:-5}
conf_of()
{
	local v
	case "$CONFIRM" in
		*:*) v=$( echo ",$CONFIRM," | sed -n "s/.*,$1:\([0-9]*\),.*/\1/p" ); echo "${v:-5}" ;;
		*) echo "$CONFIRM" ;;
	esac
}
conf_valid()
{
	local x
	in_range "$1" 1 50 && return 0
	echo "$1" | grep -qE '^(tls|google|quic|voice|vtls|p[0-9]+):[0-9]+(,(tls|google|quic|voice|vtls|p[0-9]+):[0-9]+)*$' || return 1
	for x in $( echo "$1" | tr ',' ' ' ); do in_range "${x#*:}" 1 50 || return 1; done
}
STUCK_N=${AUTOTUNE_STUCK:-3}

run_batch()
{
	local label=$1 rep=$2 c j=0 cmd dbg line kind doms
	shift 2
	stage "measuring $label: $* of $total"
	nft_up "$@" || { echo "ERROR: cannot create the nft table"; return 1; }
	for c in "$@"; do
		set -f
		cmd=$( sed "s/--qnum=[0-9]*/--qnum=$(( AT_QBASE + c ))/; s/--fwmark=[0-9a-fA-Fx]*/--fwmark=$TM/" $AT_DIR/cmd.$c )
		dbg=
		if [ -n "$AUTOTUNE_NFQ_DEBUG" ]; then
			: > $AT_DIR/nfq.$c.log; chmod 666 $AT_DIR/nfq.$c.log
			dbg="--debug=@$AT_DIR/nfq.$c.log"
		fi
		start-stop-daemon -S -b -m -p $AT_DIR/nfq.$c.pid -x "$ZAPRET_BASE/nfq2/nfqws2" -- $dbg $cmd
		set +f
	done
	for c in "$@"; do
		wait_queue $(( AT_QBASE + c )) $AT_DIR/nfq.$c.pid || echo "  WARNING: test nfqws2 for candidate $c did not start"
	done
	[ -n "$AUTOTUNE_NFQ_DEBUG" ] && nft list table inet $NFT_T > $AT_DIR/nft.dump 2>&1
	for c in "$@"; do
		line=$( awk -F'|' -v N=$c '$1 == N' $AT_DIR/queue )
		kind=$( echo "$line" | cut -d'|' -f3 ); doms=$( echo "$line" | cut -d'|' -f4 )
		if [ -n "$ONLY_DOM" ]; then
			measure_one $c "$kind" "$ONLY_DOM" 1
			if grep -q "^$ONLY_DOM ok" $AT_DIR/probe.$c 2>/dev/null; then
				SCREENED=pass
				measure_one $c "$kind" "$doms" "$rep"
			else
				SCREENED=fail
			fi
			continue
		fi
		measure_one $c "$kind" "$doms" "$rep" &
	done
	wait
	if [ -n "$WITH1620" ] && [ "$SCREENED" != fail ]; then
		for c in "$@"; do
			[ "$( awk -F'|' -v N=$c '$1 == N { print $2 }' $AT_DIR/queue )" = tls ] && t1620_one $c
		done
	fi
	if [ -n "$WITHBRW" ] && [ "$SCREENED" != fail ]; then
		for c in "$@"; do
			[ "$( awk -F'|' -v N=$c '$1 == N { print $3 }' $AT_DIR/queue )" = tls ] && brw_one $c
		done
	fi
	if [ -n "$WITHPLAY" ] && [ "$SCREENED" != fail ]; then
		for c in "$@"; do
			[ "$( awk -F'|' -v N=$c '$1 == N { print $3 }' $AT_DIR/queue )" = tls ] && play_one $c
		done
	fi
	if [ -z "$AUTOTUNE_PROBE" ] && [ "$AUTOTUNE_HARD" != 0 ]; then
		for c in "$@"; do
			[ "$( awk -F'|' -v N=$c '$1 == N { print $3 "|" $5 }' $AT_DIR/queue )" = "tls|baseline" ] && hard_one $c
		done
	fi
	stop_instances
	nft_down
	write_results
	for c in "$@"; do
		line=$( awk -F'|' -v N=$c '$1 == N' $AT_DIR/queue )
		set -- $( score $c "" ) $( awk '$2 == "stall" { n++ } END { print n + 0 }' $AT_DIR/probe.$c 2>/dev/null )
		echo "  [$c] $( echo "$line" | cut -d'|' -f2 ) $( echo "$line" | cut -d'|' -f5 ): $1/$2 ok, $4 stalled, avg $3 ms$( cdn_summary $c )$( [ -f $AT_DIR/t1620.$c ] && awk '$2 == "pass" { p++ } $2 == "freeze" { f++ } END { printf ", TCP 16-20: %d/%d", p, p + f }' $AT_DIR/t1620.$c )$( [ -f $AT_DIR/brw.$c ] && awk '$2 == "pass" { p++ } END { printf ", browser-like: %d/%d", p, NR }' $AT_DIR/brw.$c )$( [ -f $AT_DIR/play.$c ] && awk '$1 == "burst" { b++; if ($3 == "pass") bp++ } $1 == "hold" && $3 != "skip" { h++; if ($3 == "pass") hp++ } END { printf ", burst: %d/%d", bp, b; if (h) printf ", held: %d/%d", hp, h }' $AT_DIR/play.$c )  $( echo "$line" | cut -d'|' -f6- )"
	done
	return 0
}

prepare()
{
	local line=$1 p kind doms src c opt tmpcfg cmd
	p=$( echo "$line" | cut -d'|' -f1 ); kind=$( echo "$line" | cut -d'|' -f2 )
	doms=$( echo "$line" | cut -d'|' -f3 ); src=$( echo "$line" | cut -d'|' -f4 )
	c=$( echo "$line" | cut -d'|' -f5- )
	build_cmd $((n + 1)) $p "$c" $( [ "$src" = baseline ] && echo 1 ) || return 1
	n=$((n + 1))
	echo "$n|$p|$kind|$doms|$src|$c" >> $AT_DIR/queue
	return 0
}

check_reason()
{
	grep -iE 'not exist|not accessible|error' $AT_DIR/check.log | head -n 1 | grep . ||
		grep 'FAIL' $AT_DIR/check.log | head -n 1
}

build_cmd()
{
	local p=$2 c=$3 bare=$4 opt tmpcfg
	valid_strategy "$c" || { echo "  skipped (unexpected characters): $c"; return 1; }
	opt=$( cfg_file_get_param $AT_ORIG NFQWS2_OPT | OPT_BARE=$bare opt_tool render $p "$c" | decl_fix | tr '\n' ' ' )
	tmpcfg=$AT_DIR/config.cand
	cp -f $AT_ORIG $tmpcfg
	cfg_file_set_param $tmpcfg NFQWS2_OPT "$opt" str || { echo "  skipped (cannot build the config): $c"; return 1; }
	if ! nice -n 19 "$EXE_DIR/check-opt.sh" -c $tmpcfg -p > $AT_DIR/check.log 2>&1; then
		echo "  rejected by nfqws2: $c"
		echo "    $( check_reason )"
		return 1
	fi
	sed -n 's/^CMDLINE: //p' $AT_DIR/check.log > $AT_DIR/cmd.$1
	return 0
}

ch_hex()
{
	awk -v D="$1" -v S="$$" 'BEGIN {
		srand(); srand(srand() + S)
		for (i = 32; i < 127; i++) ord[sprintf("%c", i)] = i
		sni = ""; for (i = 1; i <= length(D); i++) sni = sni sprintf("%02x", ord[substr(D, i, 1)])
		n = length(D)
		ext = E("0a0a", "") \
			E("0000", h4(n + 3) "00" h4(n) sni) \
			E("0017", "") E("ff01", "00") \
			E("000a", "000a" "0a0a" "11ec" "001d" "0017" "0018") \
			E("000b", "0100") E("0023", "") \
			E("0010", "000c" "026832" "08687474702f312e31") \
			E("0005", "0100000000") \
			E("000d", "0010" "0403" "0804" "0401" "0503" "0805" "0501" "0806" "0601") \
			E("0012", "")
		k = ""
		for (i = 0; i < 384; i++) {
			a = int(rand() * 3329); b = int(rand() * 3329)
			k = k sprintf("%02x%02x%02x", a % 256, int(a / 256) + (b % 16) * 16, int(b / 16))
		}
		ks = "0a0a" "0001" "00" "11ec" "04c0" k R(32) R(32) "001d" "0020" R(32)
		ext = ext E("0033", h4(length(ks) / 2) ks) \
			E("002d", "0101") \
			E("002b", "06" "0a0a" "0304" "0303") \
			E("001b", "020002") \
			E("44cd", "0003026832") \
			E("1a1a", "00")
		cs = "0a0a" "1301" "1302" "1303" "c02b" "c02f" "c02c" "c030" "cca9" "cca8" "c013" "c014" "009c" "009d" "002f" "0035"
		b = "0303" R(32) "20" R(32) h4(length(cs) / 2) cs "0100" h4(length(ext) / 2) ext
		hs = "01" "00" h4(length(b) / 2) b
		print "160301" h4(length(hs) / 2) hs
	}
	function h4(v) { return sprintf("%04x", v) }
	function R(c,   o, j) { o = ""; for (j = 0; j < c; j++) o = o sprintf("%02x", int(rand() * 256)); return o }
	function E(t, body) { return t h4(length(body) / 2) body }'
}

brw_probe()
{
	local n=$1 d=$3 ip r fp pf=$AT_DIR/brw.$1.$2.pid ff=$AT_DIR/brw.$1.$2.fifo
	ip=$( at_ips "$d" | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' | head -n 1 )
	rm -f $ff $pf
	if [ -z "$ip" ] || ! mkfifo $ff 2>/dev/null; then
		echo "$d fail" >> $AT_DIR/brw.$n
		return
	fi
	( exec 9> $ff; printf "$( ch_hex "$d" | sed 's/../\\x&/g' )" >&9; sleep $AT_TMO; kill "$( cat $pf 2>/dev/null )" 2>/dev/null ) &
	fp=$!
	r=$( start-stop-daemon -S -m -p $pf -c 0:$BGID -x /bin/busybox -- nc $ip 443 < $ff 2>/dev/null | hexdump -v -n 1 -e '1/1 "%02x"' 2>/dev/null )
	kill "$( cat $pf 2>/dev/null )" $( pgrep -P $fp 2>/dev/null ) $fp 2>/dev/null
	wait $fp 2>/dev/null
	rm -f $ff $pf
	case "$r" in 16|15) echo "$d pass" ;; *) echo "$d fail" ;; esac >> $AT_DIR/brw.$n
}

brw_one()
{
	local n=$1 q=$(( AT_QBASE + $1 )) d i=0 c
	: > $AT_DIR/brw.$n
	for c in bloc bout bin; do nft flush chain inet $NFT_T $c 2>/dev/null; done
	nft "add rule inet $NFT_T bloc meta skgid $BGID tcp dport 443 ct mark set ct mark or $LCB" &&
	nft "add rule inet $NFT_T bout tcp dport 443 ct mark and $LCB != 0 mark and $TM == 0 ct original packets 1-$PTO meta mark set meta mark or $DM queue num $q bypass" &&
	nft "add rule inet $NFT_T bin tcp sport 443 ct mark and $LCB != 0 ct reply packets 1-$PTI meta mark set meta mark or $DM queue num $q bypass" || { rm -f $AT_DIR/brw.$n; return 1; }
	for d in $( awk -v P="$( awk -F'|' -v N=$n '$1 == N { print $2 }' $AT_DIR/queue )" -v H=$AT_DIR/hard '
			BEGIN { while ((getline l < H) > 0) { split(l, f, "|"); if (f[1] == P) hd[f[2]] = 1 } }
			$2 == "ok" && $1 !~ /^cdn:/ && !($1 in hd) && !seen[$1]++ { print $1 }' $AT_DIR/probe.$n 2>/dev/null | head -n 8 ); do
		i=$((i + 1))
		brw_probe $n $i "$d" 2>/dev/null &
	done
	wait
	for c in bloc bout bin; do nft flush chain inet $NFT_T $c 2>/dev/null; done
}

PLAY_BURST=${AUTOTUNE_BURST:-8}
PLAY_HOLD=${AUTOTUNE_HOLD:-12}
PLAY_HOLD_DOMS=3

play_hold()
{
	local n=$1 d=$2 i=0
	[ "$( "$CURLT" -4 -s $TLSOPT $AUTOTUNE_CURL_OPT --local-port "$( slot_ports $n )" --max-time $AT_TMO -A "$UA" -w '%{num_connects}/' 		-o /dev/null "https://$d/" -o /dev/null "https://$d/" 2>/dev/null )" = 1/0/ ] || { echo "hold $d skip 0/$PLAY_HOLD" >> $AT_DIR/play.$n; return 0; }
	set --
	while [ $i -lt $PLAY_HOLD ]; do i=$((i + 1)); set -- "$@" -o /dev/null "https://$d/"; done
	"$CURLT" -4 -s $TLSOPT $AUTOTUNE_CURL_OPT --local-port "$( slot_ports $n )" --rate 1/s --fail-early --max-time $AT_TMO -A "$UA" \
		-w '%{http_code} %{num_connects}\n' "$@" 2>/dev/null |
		awk -v D="$d" -v N=$PLAY_HOLD '
			$1 != "" { t++; if ($1 != "000") a++; if (t > 1 && $2 + 0 == 0) reused++ }
			END { print "hold " D " " ((a + 0 < N + 0) ? "fail" : (reused ? "pass" : "skip")) " " a + 0 "/" N }' >> $AT_DIR/play.$n
}

play_one()
{
	local n=$1 ports doms d i=0 nd
	ports=$( slot_ports $n )
	doms=$( awk '$1 !~ /^cdn:/ { t[$1]++; if ($2 == "ok") o[$1]++ } END { for (d in t) if (o[d] == t[d]) print d }' $AT_DIR/probe.$n 2>/dev/null | sort | head -n $PLAY_BURST )
	[ -n "$doms" ] || return 0
	: > $AT_DIR/play.$n
	set -- $doms; nd=$#
	while [ $i -lt $PLAY_BURST ]; do
		eval "d=\${$(( i % nd + 1 ))}"
		i=$((i + 1))
		( case "$( probe "$d" tls "$ports" )" in ok*) echo "burst $d pass" ;; *) echo "burst $d fail" ;; esac >> $AT_DIR/play.$n ) &
	done
	wait
	[ -n "$HOLDOK" ] && ! grep -q ' fail$' $AT_DIR/play.$n || return 0
	i=0
	for d in $doms; do
		i=$((i + 1)); [ $i -le $PLAY_HOLD_DOMS ] || break
		play_hold $n "$d" &
	done
	wait
}

play_enable()
{
	WITHPLAY=; HOLDOK=
	[ -z "$AUTOTUNE_PROBE" ] && [ "$AUTOTUNE_PLAYER" != 0 ] && [ "$PLAY_BURST" -gt 0 ] 2>/dev/null || return 0
	WITHPLAY=1
	[ "$PLAY_HOLD" -gt 0 ] 2>/dev/null && "$CURLT" --help all 2>/dev/null | grep -q -- '--rate' && HOLDOK=1
	echo "Player-like check on: $PLAY_BURST connections at once$( [ -n "$HOLDOK" ] && echo ", then a connection held for $PLAY_HOLD s" || echo " (no held connection: this curl has no --rate)" )"
}

HARD_SNI=${AUTOTUNE_NEUTRAL_SNI:-iana.org}
HARD_TRIES=4

hard_silent()
{
	local out
	out=$( "$CURLT" -4 -s -k -o /dev/null $TLSOPT $AUTOTUNE_CURL_OPT --local-port "$1" --connect-to "$HARD_SNI:443:$2:443" --max-time $AT_TMO \
		-w '%{http_code} %{time_appconnect}' "https://$HARD_SNI/" 2>/dev/null )
	[ $? = 28 ] && [ "${out%% *}" = 000 ] && [ -z "$( echo "${out#* }" | tr -d '0.' )" ]
}

net24()
{
	local d
	for d in "$@"; do at_ips "$d"; done | awk -F. 'NF == 4 && $4 ~ /^[0-9]+$/ { print $1 "." $2 "." $3 }' | sort -u
}

is_ispcache()
{
	echo "$1" | grep -qE '^rr[0-9]+---sn-[a-z0-9]+-[a-z0-9]+\.googlevideo\.com$'
}

hard_one()
{
	local n=$1 p ports closed d nets i
	p=$( awk -F'|' -v N=$n '$1 == N { print $2 }' $AT_DIR/queue ); ports=$( slot_ports $n )
	closed=$( awk '$1 !~ /^cdn:/ && $1 !~ /^rr[0-9]+---sn-[a-z0-9]+-[a-z0-9]+\.googlevideo\.com$/ { t[$1]++; if ($2 == "ok") o[$1]++ } END { for (d in t) if (!o[d]) print d }' $AT_DIR/probe.$n 2>/dev/null )
	for d in $closed; do
		(
			silent=0; answered=0; i=0
			while [ $i -lt $HARD_TRIES ] && [ $silent -lt 2 ] && [ $answered -lt 3 ]; do
				i=$((i + 1))
				if hard_silent "$ports" "$d"; then silent=$((silent + 1)); else answered=$((answered + 1)); fi
			done
			[ $silent -ge 2 ] && echo "$p|$d" >> $AT_DIR/hard
		) &
	done
	wait
	nets=$( net24 $( awk -F'|' -v P="$p" '$1 == P { print $2 }' $AT_DIR/hard 2>/dev/null ) | tr '\n' ' ' )
	[ -n "$nets" ] || return 0
	for d in $closed; do
		grep -qxF "$p|$d" $AT_DIR/hard && continue
		for i in $( net24 "$d" ); do
			case " $nets " in *" $i "*) echo "$p|$d" >> $AT_DIR/hard; break ;; esac
		done
	done
}

brw_enable()
{
	WITHBRW=
	[ -n "$SKG" ] && [ -z "$AUTOTUNE_PROBE" ] && [ "$AUTOTUNE_BROWSER" != 0 ] || return 0
	command -v nc >/dev/null 2>&1 && command -v hexdump >/dev/null 2>&1 && command -v mkfifo >/dev/null 2>&1 || {
		echo "NOTE: no nc, hexdump or mkfifo: the browser-like check is skipped"; return 0; }
	WITHBRW=1
	echo "Browser-like check on: a ClientHello like Chrome's (two packets, post-quantum key share) to every domain"
}

T1620_N=${AUTOTUNE_1620_N:-6}
t1620_prepare()
{
	local cache=/tmp/zapret2.d/diag-suite.json url="https://raw.githubusercontent.com/hyperion-cs/dpi-checkers/main/ru/tcp-16-20/suite.v2.json"
	local i h prov hosts= provs=" " k=0
	: > $AT_DIR/t1620.hosts
	if [ -n "${AUTOTUNE_1620_HOSTS+x}" ]; then
		hosts=$AUTOTUNE_1620_HOSTS
	else
		if [ ! -s $cache ] || [ -n "$( find $cache -mmin +1440 2>/dev/null )" ]; then
			curl -s --max-time 15 "$url" -o $cache.new 2>/dev/null && jsonfilter -i $cache.new -e '@[0].host' >/dev/null 2>&1 &&
				mv -f $cache.new $cache
			rm -f $cache.new
		fi
		i=0
		while [ -s $cache ] && [ $k -lt $(( T1620_N * 2 )) ]; do
			h=$( jsonfilter -i $cache -e "@[$i].host" 2>/dev/null ); [ -z "$h" ] && break
			prov=$( jsonfilter -i $cache -e "@[$i].provider" 2>/dev/null | tr -c 'A-Za-z0-9\n' '_' )
			i=$((i + 1))
			case "$provs" in *" $prov "*) continue ;; esac
			echo "$h" | grep -qE '^[A-Za-z0-9.-]+$' || continue
			provs="$provs$prov "; hosts="$hosts $h"; k=$((k + 1))
		done
		[ -z "$hosts" ] && hosts="esm.sh justice.gov amplifon.com ui-arts.com cdn.eso.org cdn.apple-mapkit.com"
	fi
	[ -n "$hosts" ] || return 1
	head -c 65536 /dev/urandom > $AT_DIR/body
	for h in $hosts; do
		( "$CURLT" -s -o /dev/null -I $AUTOTUNE_CURL_OPT -A "$UA" --max-time $AT_TMO "https://$h/" 2>/dev/null && echo "$h" >> $AT_DIR/t1620.hosts ) &
	done
	wait
	head -n $T1620_N $AT_DIR/t1620.hosts > $AT_DIR/t1620.h && mv -f $AT_DIR/t1620.h $AT_DIR/t1620.hosts
	[ -s $AT_DIR/t1620.hosts ]
}

t1620_one()
{
	local n=$1 ports h rc
	ports=$( slot_ports $n )
	: > $AT_DIR/t1620.$n
	for h in $( cat $AT_DIR/t1620.hosts ); do
		(
			for try in 1 2; do
				"$CURLT" -s -o /dev/null $AUTOTUNE_CURL_OPT -A "$UA" --local-port "$ports" --max-time $AT_TMO_CDN -X POST \
					--data-binary "@$AT_DIR/body" -H 'content-type: application/octet-stream' "https://$h/" 2>/dev/null
				rc=$?
				[ $rc = 0 ] && break
			done
			case $rc in 0) r=pass ;; 28) r=freeze ;; *) r=other ;; esac
			echo "$h $r" >> $AT_DIR/t1620.$n
		) &
	done
	wait
}

score()
{
	awk -v EX="$2" -v THR="$AT_DIR/cdn.thr" '
		BEGIN {
			n = split(EX, a, " "); for (i = 1; i <= n; i++) ex[a[i]] = 1
			while ((getline l < THR) > 0) { split(l, f, " "); thr[f[1]] = f[2] }
		}
		$1 in ex { next }
		$1 ~ /^cdn:/ {
			if (!($1 in thr)) next
			t++; if ($2 == "ok" && $4 + 0 >= thr[$1]) { ok++; sum += $3 }
			next
		}
		{ t++; if ($2 == "ok") { ok++; sum += $3 } }
		END { printf "%d %d %d", ok, t, (ok ? sum / ok : 0) }' $AT_DIR/probe.$1 2>/dev/null
}

cdn_summary()
{
	awk -v THR="$AT_DIR/cdn.thr" '
		BEGIN { while ((getline l < THR) > 0) { split(l, f, " "); thr[f[1]] = f[2] } }
		$1 ~ /^cdn:/ { t++; if ($2 == "ok") { sp += $4; n++; if (!($1 in thr) || $4 + 0 >= thr[$1]) ok++ } }
		END { if (t) printf ", CDN %d/%d (%d KB/s)", ok, t, (n ? sp / n / 1024 : 0) }' $AT_DIR/probe.$1 2>/dev/null
}

FAST_G=${AUTOTUNE_GROUP:-1024}
FAST_W=${AUTOTUNE_WORKERS:-16}
FAST_MARK=0xFFFF
FAST_PLO=${AUTOTUNE_FAST_PLO:-20000}
FAST_PHI=${AUTOTUNE_FAST_PHI:-32767}
FAST_PP=3
FAST_CUR=/tmp/zapret2.d/autotune.ports

fast_supported()
{
	[ -n "$AUTOTUNE_FAST_FORCE" ] && return 0
	"$ZAPRET_BASE/nfq2/nfqws2" --help 2>&1 | grep -q -- '--filter-mark'
}

fast_window()
{
	local c
	c=$( cat $FAST_CUR.$1 2>/dev/null ); case "$c" in ''|*[!0-9]*) c=0 ;; esac
	[ $(( c + $2 )) -gt $4 ] && c=0
	echo $(( c + $2 )) > $FAST_CUR.$1
	echo $(( $3 + c ))
}

fast_opt()
{
	awk -F'|' -v G="$1" -v T="$2" -v M="$FAST_MARK" '
		{ s = substr($0, index($0, "|") + 1)
		  out = out (out == "" ? "" : " --new ") T (T == "" ? "" : " ") "--filter-mark=" $1 "/" M " " s }
		END { print (G == "" ? "" : G " ") out }' "$3" | decl_fix | tr '\n' ' '
}

fast_valid()
{
	local tmpcfg=$AT_DIR/config.fast
	cp -f $AT_ORIG $tmpcfg
	cfg_file_set_param $tmpcfg NFQWS2_OPT "$1" str || return 1
	nice -n 19 "$EXE_DIR/check-opt.sh" -c $tmpcfg -p > $AT_DIR/check.log 2>&1 || return 1
	sed -n 's/^CMDLINE: //p' $AT_DIR/check.log > $AT_DIR/fast.cmd
}

fast_bisect()
{
	local f=$1 n h
	if fast_valid "$( fast_opt "$gl" "$tpl" $f )"; then
		cat $f >> $AT_DIR/fast.ok
		return 0
	fi
	n=$( grep -c . $f )
	if [ "$n" -le 1 ]; then
		[ "$n" = 1 ] && echo "  rejected by nfqws2: $( cut -d'|' -f2- $f )" &&
			echo "    $( check_reason )"
		return 0
	fi
	h=$(( n / 2 ))
	head -n $h $f > $f.a
	tail -n +$(( h + 1 )) $f > $f.b
	fast_bisect $f.a
	fast_bisect $f.b
	rm -f $f.a $f.b
}

fast_nft()
{
	local q=$1
	nft_down
	cat > $AT_DIR/fast.nft <<-EOF
	add table inet $NFT_T
	add set inet $NFT_T ps { type inet_service; flags interval; }
	add map inet $NFT_T pm { type inet_service : mark; flags interval; }
	add chain inet $NFT_T out { type filter hook postrouting priority 99; }
	add chain inet $NFT_T in { type filter hook prerouting priority -103; }
	add chain inet $NFT_T predefrag { type filter hook output priority -403; }
	add chain inet $NFT_T local { type filter hook output priority -150; }
	add rule inet $NFT_T predefrag mark and $TM != 0 notrack
	add rule inet $NFT_T local ${SKG}tcp dport $TCPD tcp sport @ps ct mark set ct mark or $LCT
	add rule inet $NFT_T local ${SKG}udp dport $UDPD udp sport @ps ct mark set ct mark or $LCT
	add rule inet $NFT_T out ct mark and $LCT != 0 mark and $TM == 0 tcp dport $TCPD ct original packets 1-$PTO meta mark set tcp sport map @pm queue num $q bypass
	add rule inet $NFT_T out ct mark and $LCT != 0 mark and $TM == 0 udp dport $UDPD ct original packets 1-$PUO meta mark set udp sport map @pm queue num $q bypass
	add rule inet $NFT_T in ct mark and $LCT != 0 tcp sport $TCPD tcp dport @ps ct reply packets 1-$PTI meta mark set meta mark or $DM queue num $q bypass
	add rule inet $NFT_T in ct mark and $LCT != 0 udp sport $UDPD udp dport @ps ct reply packets 1-$PUI meta mark set meta mark or $DM queue num $q bypass
	EOF
	nft -f $AT_DIR/fast.nft
}

fast_ports()
{
	[ -s "$1" ] || return 0
	awk -F'|' -v T=$NFT_T -v D=$(( DM )) '
		{ m = m (m == "" ? "" : ", ") $3 " : " sprintf("0x%x", D + $2); s = s (s == "" ? "" : ", ") $3
		  if (NR % 256 == 0) { print "add element inet " T " pm { " m " }"; print "add element inet " T " ps { " s " }"; m = s = "" } }
		END { if (m != "") { print "add element inet " T " pm { " m " }"; print "add element inet " T " ps { " s " }" } }' "$1" > $AT_DIR/fast.el
	nft -f $AT_DIR/fast.el
}

fast_lanes()
{
	local f=$1 w=$2 cmd=$3 l
	rm -f $AT_DIR/fast.lane.*
	awk -v W=$w -v D=$AT_DIR '{ print > (D "/fast.lane." ((NR - 1) % W)) }' $f
	for l in $AT_DIR/fast.lane.*; do
		[ -f "$l" ] || continue
		(
			while IFS='|' read -r c i ports; do
				$cmd $c "$ports"
			done < $l
		) &
	done
	wait
	rm -f $AT_DIR/fast.lane.*
}

fast_scan_one()
{
	echo "$FD $( probe_scan "$FD" "$FK" "$2" )" > $AT_DIR/probe.$1.tmp
	mv -f $AT_DIR/probe.$1.tmp $AT_DIR/probe.$1
}

fast_univ_one()
{
	local c=$1 d
	: > $AT_DIR/probe.$c.u
	for d in $FO; do
		( echo "$d $( probe_scan "$d" "$FK" "$2" )" >> $AT_DIR/probe.$c.u ) &
	done
	wait
	cat $AT_DIR/probe.$c $AT_DIR/probe.$c.u > $AT_DIR/probe.$c.tmp
	mv -f $AT_DIR/probe.$c.tmp $AT_DIR/probe.$c
	rm -f $AT_DIR/probe.$c.u
}

fast_group()
{
	local p=$1 f=$2 gl tpl q kind doms excl np nb pb bw cap lanes w0 nq
	gl=$( cfg_file_get_param $AT_ORIG NFQWS2_OPT | opt_tool split $p )
	tpl=$( echo "$gl" | sed -n 2p ); gl=$( echo "$gl" | sed -n 1p )
	awk -F'|' -v IN=$AT_DIR/fast.in -v LN=$AT_DIR/fast.lines -v RE='^--[A-Za-z0-9 _.,:=+/<>@%#~!-]*$' '
		BEGIN { printf "" > IN; printf "" > LN }
		{ s = $0; for (k = 1; k <= 4; k++) s = substr(s, index(s, "|") + 1)
		  if (s !~ RE) { print "  skipped (unexpected characters): " s; next }
		  i++; print i "|" s > IN; print i "|" $0 > LN }' $f
	[ -s $AT_DIR/fast.in ] || return 0
	: > $AT_DIR/fast.ok
	stage "fast $p: nfqws2 check of $( grep -c . $AT_DIR/fast.in ) candidates"
	fast_bisect $AT_DIR/fast.in
	[ -s $AT_DIR/fast.ok ] || { echo "  the group is rejected by nfqws2"; return 0; }
	if [ $( grep -c . $AT_DIR/fast.ok ) != $( grep -c . $AT_DIR/fast.in ) ]; then
		fast_valid "$( fast_opt "$gl" "$tpl" $AT_DIR/fast.ok )" || { echo "  the group is rejected by nfqws2"; return 0; }
	fi
	w0=$( fast_window scan $(( $( grep -c . $AT_DIR/fast.ok ) * FAST_PP )) $FAST_PLO $(( 2 * FAST_G * FAST_PP )) )
	nq=$n
	awk -F'|' -v N=$n -v L=$AT_DIR/fast.lines -v Q=$AT_DIR/queue -v W0=$w0 -v PP=$FAST_PP '
		FILENAME == L { ln[$1] = substr($0, index($0, "|") + 1); next }
		{ N++; k++; a = W0 + (k - 1) * PP; print N "|" ln[$1] >> Q; print N "|" $1 "|" a "-" (a + PP - 1) }' \
		$AT_DIR/fast.lines $AT_DIR/fast.ok > $AT_DIR/fast.map
	n=$(( n + $( grep -c . $AT_DIR/fast.map ) ))
	: > $AT_DIR/fast.lines
	q=$(( AT_QBASE + 999 ))
	stage "fast scan $p: candidates $(( nq + 1 ))-$n of $total in one nfqws2"
	fast_nft $q && fast_ports $AT_DIR/fast.map || { echo "ERROR: cannot create the nft table"; return 1; }
	set -f
	start-stop-daemon -S -b -m -p $AT_DIR/nfq.fast.pid -x "$ZAPRET_BASE/nfq2/nfqws2" -- \
		$( sed "s/--qnum=[0-9]*/--qnum=$q/; s/--fwmark=[0-9a-fA-Fx]*/--fwmark=$TM/" $AT_DIR/fast.cmd )
	set +f
	if ! wait_queue $q $AT_DIR/nfq.fast.pid; then
		echo "ERROR: the test nfqws2 of the group did not start"
		stop_instances; nft_down
		return 0
	fi
	FD=$( first_domain $( head -n 1 $AT_DIR/fast.map | cut -d'|' -f1 ) )
	FK=$( awk -F'|' -v P="$p" '$1 == P { print $2; exit }' $AT_DIR/pdoms )
	doms=$( awk -F'|' -v P="$p" '$1 == P { print $3; exit }' $AT_DIR/pdoms )
	excl=$( awk -F'|' -v P="$p" '$1 == P { print $2 }' $AT_DIR/excl )
	FO=$( echo "$doms" | tr ',' '\n' | awk -v F="$FD" -v E=" $excl " '$0 != "" && $0 != F && $0 !~ /^cdn:/ && index(E, " " $0 " ") == 0' | tr '\n' ' ' )
	if [ -n "$FD" ]; then
		fast_lanes $AT_DIR/fast.map $FAST_W fast_scan_one
	fi
	awk -F'|' -v D=$AT_DIR '{ f = D "/probe." $1; if ((getline l < f) > 0 && l ~ / ok( |$)/) print; close(f) }' $AT_DIR/fast.map > $AT_DIR/fast.pass
	np=$( grep -c . $AT_DIR/fast.pass )
	echo "  $np of $( grep -c . $AT_DIR/fast.map ) answered on the first blocked domain"
	[ $np = 0 ] && awk -F'|' -v D=$AT_DIR '{ f = D "/probe." $1; if ((getline l < f) > 0) { n = split(l, w, " "); r = ""; for (i = 2; i <= n; i++) if (w[i] !~ /^t=/) r = r " " w[i]; c[r]++ } close(f) }
		END { for (r in c) print c[r] "x" r }' $AT_DIR/fast.map | sort -rn | head -n 3 | sed 's/^/  failures: /'
	set -- $FO; nb=$#
	if [ $np -gt 0 ] && [ $nb -gt 0 ]; then
		pb=$(( nb + 2 ))
		bw=$(( ( FAST_PHI - FAST_PLO - 2 * FAST_G * FAST_PP + 1 ) / 2 ))
		cap=$(( bw / pb ))
		[ $np -gt $cap ] && echo "  NOTE: ports for $cap of them on all domains; the rest keeps only the first domain"
		awk -F'|' -v B=$( fast_window univ $(( ( np > cap ? cap : np ) * pb )) $(( FAST_PLO + 2 * FAST_G * FAST_PP )) $(( 2 * bw )) ) -v PB=$pb -v CAP=$cap \
			'NR <= CAP + 0 { a = B + (NR - 1) * PB; print $1 "|" $2 "|" a "-" (a + PB - 1) }' $AT_DIR/fast.pass > $AT_DIR/fast.univ
		fast_ports $AT_DIR/fast.univ || echo "ERROR: cannot add the ports of the domain probes"
		stage "fast $p: $np candidates on all $(( nb + 1 )) domains"
		lanes=$(( FAST_W / nb )); [ $lanes -lt 1 ] && lanes=1
		fast_lanes $AT_DIR/fast.univ $lanes fast_univ_one
	fi
	stop_instances
	nft_down
	awk -F'|' -v D=$AT_DIR -v NB=$(( nb + 1 - $( cat $AT_DIR/hard 2>/dev/null | grep -c "^$p|" ) )) -v P=$AT_DIR/fast.pass -v PR="$p" '
		BEGIN { while ((getline l < P) > 0) { split(l, a, "|"); want[a[1]] = 1 }
		        H = D "/hard"; while ((getline l < H) > 0) { split(l, a, "|"); if (a[1] == PR) hd[a[2]] = 1 } }
		($1 in want) { f = D "/probe." $1; split("", okd); k = 0
		  while ((getline l < f) > 0) { split(l, b, " "); if (b[2] == "ok" && !(b[1] in okd) && !(b[1] in hd)) { okd[b[1]] = 1; k++ } }
		  close(f)
		  s = $6; for (i = 7; i <= NF; i++) s = s "|" $i
		  if (k >= NB + 0) { all++; print "  ** all " NB " domains opened: " s } }
		END { print "  " (all + 0) " of " NP " opened all " NB " domains" }' NP=$np $AT_DIR/queue
	consolidate $( cut -d'|' -f1 $AT_DIR/fast.map )
	write_results
	return 0
}

fast_limits()
{
	local c ma b s e per g w wm gm t
	c=$( awk '/^Cpus_allowed_list:/ { n = split($2, a, ","); for (i = 1; i <= n; i++) { if (split(a[i], r, "-") == 2) k += r[2] - r[1] + 1; else k++ } print k + 0 }' /proc/self/status 2>/dev/null )
	[ "${c:-0}" -ge 1 ] 2>/dev/null || c=$( grep -c '^processor' /proc/cpuinfo 2>/dev/null )
	[ "${c:-0}" -ge 1 ] 2>/dev/null || c=1
	ma=$( awk '/^MemAvailable:/ { print $2; f = 1 } END { if (!f) print 0 }' /proc/meminfo 2>/dev/null )
	[ "${ma:-0}" -gt 0 ] 2>/dev/null || ma=$( awk '/^(MemFree|Cached):/ { s += $2 } END { print s + 0 }' /proc/meminfo 2>/dev/null )
	[ "${ma:-0}" -gt 0 ] 2>/dev/null || ma=65536
	s=$( cut -d' ' -f1 /proc/uptime | tr -d . )
	awk 'BEGIN { for (i = 0; i < 50000; i++) x += i % 7 }'
	e=$( cut -d' ' -f1 /proc/uptime | tr -d . )
	b=$(( ( e - s ) * 10 )); [ $b -lt 10 ] && b=10
	if [ $b -le 400 ]; then g=1024; t=2
	elif [ $b -le 1200 ]; then g=512; t=3
	else g=256; t=4
	fi
	per=3072
	{ [ "$CURLT" = "$CURL_H3_BIN" ] || [ "$CURLQ" = "$CURL_H3_BIN" ]; } && per=8192
	w=$(( c * 840 / b )); [ $w -gt 16 ] && w=16; [ $w -lt 2 ] && w=2
	wm=$(( ma / 4 / per )); [ $w -gt $wm ] && w=$wm; [ $w -lt 1 ] && w=1
	gm=$(( ma / 10 / 6 )); [ $g -gt $gm ] && g=$gm; [ $g -lt 16 ] && g=16
	[ -n "$AUTOTUNE_GROUP" ] || FAST_G=$g
	[ -n "$AUTOTUNE_WORKERS" ] || FAST_W=$w
	[ -n "$AUTOTUNE_TMO_SCAN" ] || AT_TMO_SCAN=$t
	echo "NOTE: fast method on this router: up to $FAST_G strategies per test nfqws2, $FAST_W probes at a time, ${AT_TMO_SCAN} s each ($c CPU cores, $(( ma / 1024 )) MB RAM available, CPU test $b ms)"
}

FAM_MIN=${AUTOTUNE_FAMILY_MIN:-400}
FAM_REP=${AUTOTUNE_FAMILY_REP:-6}
FAM_AWK='
function fam(s,   n, a, i, t, k, fl, bl) {
	k = ""; n = split(s, a, " ")
	for (i = 1; i <= n; i++) if (a[i] ~ /^--lua-desync=/) { t = a[i]; sub(/^--lua-desync=/, "", t); sub(/:.*/, "", t); k = k "+" t }
	fl = ""
	if (s ~ /autottl=/) fl = fl ",autottl"; else if (s ~ /ip6?_ttl=/) fl = fl ",ttl"
	if (s ~ /badsum/) fl = fl ",badsum"
	if (s ~ /tcp_md5/) fl = fl ",md5"
	if (s ~ /tcp_seq=/) fl = fl ",seq"
	if (s ~ /tcp_ack=/) fl = fl ",ack"
	if (s ~ /tcp_ts=/) fl = fl ",ts"
	if (s ~ /tcp_ts_up/) fl = fl ",tsup"
	if (s ~ /ip6_(hopbyhop|destopt|routing|ah)/) fl = fl ",ip6ext"
	if (s ~ /seqovl=/) fl = fl ",seqovl"
	if (s ~ /ipfrag/) fl = fl ",ipfrag"
	if (s ~ /tls_mod=/) fl = fl ",tlsmod"
	bl = ""; t = s
	while (match(t, /blob=[A-Za-z0-9_]+/)) { bl = bl "," substr(t, RSTART + 5, RLENGTH - 5); t = substr(t, RSTART + RLENGTH) }
	return k "|" fl "|" bl
}
function strat(l,   k) { for (k = 1; k <= 4; k++) l = substr(l, index(l, "|") + 1); return l }'

fast_scan_file()
{
	local p=$1 f=$2
	while [ -s $f ]; do
		if [ $( date +%s ) -ge $deadline ]; then
			cut=1
			return 1
		fi
		head -n $FAST_G $f > $AT_DIR/fast.g
		tail -n +$(( FAST_G + 1 )) $f > $AT_DIR/fast.r; mv -f $AT_DIR/fast.r $f
		tried=$(( tried + $( grep -c . $AT_DIR/fast.g ) ))
		fast_group $p $AT_DIR/fast.g || return 1
	done
	return 0
}

fast_scan()
{
	local p cut=0 tried=0 skipped=0 np nf
	: > $AT_DIR/fast.lines
	for p in $( echo "$profiles" | tr ',' ' ' ); do
		grep "^$p|" $AT_DIR/pending.c > $AT_DIR/fast.p
		np=$( grep -c . $AT_DIR/fast.p )
		if [ "${AUTOTUNE_FAMILY:-1}" = 0 ] || [ "$np" -le "$FAM_MIN" ]; then
			fast_scan_file $p $AT_DIR/fast.p || break
			continue
		fi
		awk -v R="$FAM_REP" -v W1=$AT_DIR/fast.w1 -v REST=$AT_DIR/fast.rest "$FAM_AWK"'
			BEGIN { printf "" > W1; printf "" > REST }
			NR == FNR { c[fam(strat($0))]++; next }
			{ f = fam(strat($0)); i = ++k[f]; st = int((c[f] + R - 1) / R)
			  if (c[f] <= R + 0 || (i - 1) % st == 0) print > W1; else print f "\t" $0 > REST }
			END { n = 0; for (f in c) n++; print n }' $AT_DIR/fast.p $AT_DIR/fast.p > $AT_DIR/fast.nf
		nf=$( cat $AT_DIR/fast.nf )
		echo "scan by families ($p): $np candidates of $nf families; $( grep -c . $AT_DIR/fast.w1 ) samples first"
		fast_scan_file $p $AT_DIR/fast.w1 || break
		awk -F'|' -v P="$p" -v REST=$AT_DIR/fast.rest -v W2=$AT_DIR/fast.w2 -v W3=$AT_DIR/fast.w3 "$FAM_AWK"'
			BEGIN { printf "" > W2; printf "" > W3 }
			$1 == P && NF >= 6 && $2 + 0 > 0 && $5 != "baseline" && $5 != "current" { l = $0; for (k = 1; k <= 5; k++) l = substr(l, index(l, "|") + 1); good[fam(l)] = 1 }
			END { while ((getline l < REST) > 0) { t = index(l, "\t"); if (substr(l, 1, t - 1) in good) print substr(l, t + 1) > W2; else print substr(l, t + 1) > W3 } }' $AT_RES
		echo "  families with an answer: $( grep -c . $AT_DIR/fast.w2 ) more candidates to scan; without one: $( grep -c . $AT_DIR/fast.w3 )"
		fast_scan_file $p $AT_DIR/fast.w2 || break
		if [ -s $AT_DIR/fast.w3 ]; then
			if [ -z "$( ranked $p full | head -n 1 )" ]; then
				echo "NOTE: $p: nothing opened every site so far: the families whose samples failed are scanned too"
				fast_scan_file $p $AT_DIR/fast.w3 || break
			else
				skipped=$(( skipped + $( grep -c . $AT_DIR/fast.w3 ) ))
				echo "NOTE: $p: $( grep -c . $AT_DIR/fast.w3 ) candidates left out: no sample of their families got an answer (fewer failed connections for the filter to count against this address)"
			fi
		fi
	done
	total=$( grep -c . $AT_DIR/pending.c )
	if [ $cut = 1 ]; then
		echo "NOTE: time limit of the scan reached: $tried of $total candidates scanned"
	elif [ $skipped -gt 0 ]; then
		echo "NOTE: $tried of $total candidates scanned, $skipped left out with their families"
	else
		echo "NOTE: all $total candidates scanned"
	fi
}

ranked()
{
	awk -F'|' -v P="$1" -v M="$2" -v R=$AT_RES '
		BEGIN { while ((getline l < R) > 0) { n = split(l, f, "|")
		          if (f[1] == "#sites" && f[2] == P && f[4] > 0 && f[3] == f[4]) { t = f[5]; for (i = 6; i <= n; i++) t = t "|" f[i]; full[t] = 1 }
		          else if (f[1] == P && n >= 6 && f[2] > 0) { t = f[6]; for (i = 7; i <= n; i++) t = t "|" f[i]; ok[t] = f[2]; avg[t] = f[4] } }
		        close(R) }
		$2 == P && $5 != "baseline" && $5 != "current" {
			t = $6; for (i = 7; i <= NF; i++) t = t "|" $i
			if (!(t in ok) || (M == "full" && !(t in full))) next
			printf "%d %06d %d %09d %s\n", (P == "google" && t ~ /autottl=/), 999999 - ok[t], (t ~ /--lua-desync=(fake|fakedsplit|fakeddisorder|hostfakesplit|syndata|rst)([: ]|$)/) ? 1 : 0, avg[t], $1 }' $AT_DIR/queue | sort | awk '{ print $5 }'
}

consolidate()
{
	[ $# -gt 0 ] || return 0
	echo "$@" | tr ' ' '\n' | awk -v D=$AT_DIR '$1 != "" { f = D "/probe." $1; while ((getline l < f) > 0) print $1 " " l; close(f) }' >> $AT_DIR/probes.all
	echo "$@" | tr ' ' '\n' | awk -v D=$AT_DIR '$1 != "" { print D "/probe." $1 }' | xargs rm -f
}

failed_doms()
{
	awk -v EX="$3" -v P="$2" -v H=$AT_DIR/hard -v THR=$AT_DIR/cdn.thr '
		BEGIN { n = split(EX, a, " "); for (i = 1; i <= n; i++) ex[a[i]] = 1
		        while ((getline l < H) > 0) { split(l, f, "|"); if (f[1] == P) ex[f[2]] = 1 }
		        while ((getline l < THR) > 0) { split(l, f, " "); thr[f[1]] = f[2] } }
		($1 in ex) || ($1 ~ /^cdn:/ && !($1 in thr)) { next }
		{ t[$1]++; if ($2 == "ok" && ($1 !~ /^cdn:/ || $4 + 0 >= thr[$1])) o[$1]++ }
		END { for (d in t) if (o[d] != t[d]) printf "%s ", d }' $AT_DIR/probe.$1 2>/dev/null
}

fast_check()
{
	local p excl c w tried all max line src stuck d cn
	: > $AT_DIR/stuck
	write_results
	for p in $( echo "$profiles" | tr ',' ' ' ); do
		excl=$( awk -F'|' -v P="$p" '$1 == P { print $2 }' $AT_DIR/excl )
		all=$( ranked $p full | head -n 1 )
		{
			awk -F'|' -v P="$p" '$2 == P && $5 == "current" { print $1 }' $AT_DIR/queue
			if [ -n "$all" ]; then ranked $p full; else ranked $p any; fi
		} > $AT_DIR/top
		cn=$( conf_of $p )
		max=$(( cn * 5 )); [ -z "$all" ] && max=$cn
		[ -z "$all" ] && echo "NOTE: $p: no strategy opened every site, only the best $cn are checked again"
		: > $AT_DIR/chk
		w=0; tried=0; stuck=
		for c in $( cat $AT_DIR/top ); do
			[ $( date +%s ) -ge $(( deadline + reserve )) ] && { echo "NOTE: time limit reached during the checks"; break; }
			[ $w -ge $cn ] && break
			line=$( awk -F'|' -v N=$c '$1 == N' $AT_DIR/queue )
			src=$( echo "$line" | cut -d'|' -f5 )
			if [ "$src" != current ]; then
				[ $tried -ge $max ] && { echo "NOTE: $p: $tried checked, $w worked every time; stopping"; break; }
				tried=$((tried + 1))
			fi
			build_cmd $c $p "$( echo "$line" | cut -d'|' -f6- )" || continue
			run_batch "check alone, $rep2 full loads per domain" "$rep2" $c || break
			echo $c >> $AT_DIR/confirmed
			echo "$src $( failed_doms $c $p "$excl" )" >> $AT_DIR/chk
			set -- $( awk -v N=$STUCK_N '{ n++; for (i = 2; i <= NF; i++) c[$i]++ }
				END { if (n >= N + 0) for (d in c) if (c[d] == n) print d }' $AT_DIR/chk | sort )
			[ -n "$*" ] && [ "$*" != "$stuck" ] && echo "NOTE: $p: none of the $( grep -c . $AT_DIR/chk ) checked strategies opens every time: $*; not required from the rest"
			stuck="$*"
			w=$( awk -v S="$stuck" 'BEGIN { n = split(S, a, " "); for (i = 1; i <= n; i++) st[a[i]] = 1 }
				$1 != "current" { bad = 0; for (i = 2; i <= NF; i++) if (!($i in st)) bad = 1; if (!bad) w++ }
				END { print w + 0 }' $AT_DIR/chk )
		done
		for d in $stuck; do echo "$p|$d" >> $AT_DIR/stuck; done
	done
	[ -s $AT_DIR/stuck ] && write_results
	return 0
}

HM_MAX=${AUTOTUNE_HARDMIX_MAX:-150}
HM_PAUSE=${AUTOTUNE_HARDMIX_PAUSE:-4}
HM_K=${AUTOTUNE_HARDMIX_K:-5}
HM_TMO=${AUTOTUNE_HARDMIX_TMO:-4}
HM_PP=64
HM_FAILCOST=5400
HM_FAKE='--lua-desync=(fake|fakedsplit|fakeddisorder|hostfakesplit|syndata|rst)([: ]|$)'

hm_nodes()
{
	local p=$1 h nets c d i ip
	if [ -n "$AUTOTUNE_HARDMIX_NODES" ]; then
		for d in $AUTOTUNE_HARDMIX_NODES; do echo "${d%%:*} ${d#*:}"; done
		return 0
	fi
	h=$( awk -F'|' -v P="$p" '$1 == P { print $2 }' $AT_DIR/hard 2>/dev/null | sort -u )
	[ "$HM_KIND" = sites ] && h=
	if [ -z "$h" ]; then
		awk -F'|' -v P="$p" '$1 == P { print $3; exit }' $AT_DIR/pdoms | tr ',' '\n' |
			awk -v E=" $( awk -F'|' -v P="$p" '$1 == P { print $2 }' $AT_DIR/excl 2>/dev/null ) " -v S=$AT_DIR/stuck -v P="$p" '
				BEGIN { while ((getline l < S) > 0) { split(l, f, "|"); if (f[1] == P) st[f[2]] = 1 } }
				$0 != "" && $0 !~ /^cdn:/ && index(E, " " $0 " ") == 0 && !($0 in st)' > $AT_DIR/hm.names
		while read -r d; do
			ip=$( at_ips "$d" | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' | head -n 1 )
			[ -n "$ip" ] && echo "$d $ip"
		done < $AT_DIR/hm.names | head -n 16
		return 0
	fi
	nets=" $( net24 $h | tr '\n' ' ' ) "
	{
		echo "$h"
		for c in $( echo "$h" | sed -n 's/^rr[0-9][0-9]*---\(sn-[a-z0-9][a-z0-9]*\)\.googlevideo\.com$/\1/p' | sort -u ); do
			for i in 1 2 3 4 5 6 7 8; do echo "rr$i---$c.googlevideo.com"; done
		done
	} | awk '!s[$0]++' > $AT_DIR/hm.names
	while read -r d; do
		ip=$( at_ips "$d" | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' | head -n 1 )
		[ -n "$ip" ] || continue
		case "$nets" in *" ${ip%.*} "*) echo "$d $ip" ;; esac
	done < $AT_DIR/hm.names | awk '!s[$2]++' | head -n 16
}

hm_add()
{
	hm_i=$((hm_i + 1))
	awk -F'|' -v N=$1 -v I=$hm_i -v R=$2 '$1 == N { s = $6; for (k = 7; k <= NF; k++) s = s "|" $k; print I "|" N "|" R "|" s; exit }' $AT_DIR/queue >> $AT_DIR/hm.in
}

hm_finalists()
{
	local p=$1 c nf=0 fk=
	: > $AT_DIR/hm.in
	hm_i=0
	c=$( awk -F'|' -v P="$p" '$2 == P && $5 == "baseline" { print $1; exit }' $AT_DIR/queue ); [ -n "$c" ] && hm_add $c control
	c=$( awk -F'|' -v P="$p" '$2 == P && $5 == "current" { print $1; exit }' $AT_DIR/queue ); [ -n "$c" ] && hm_add $c current
	for c in $( ranked $p full ); do
		grep -qx "$c" $AT_DIR/confirmed 2>/dev/null || continue
		if awk -F'|' -v N=$c '$1 == N { s = $6; for (k = 7; k <= NF; k++) s = s "|" $k; print s; exit }' $AT_DIR/queue | grep -qE -- "$HM_FAKE"; then
			[ -n "$fk" ] && continue
			fk=$c
		else
			[ $nf -ge $HM_K ] && continue
			nf=$((nf + 1))
		fi
		hm_add $c cand
	done
}

hm_one()
{
	local out t nc code tt opts cb
	case "$HM_PK" in quic) opts="--http3-only"; cb=$CURLQ ;; *) opts="$TLSOPT"; cb=$CURLT ;; esac
	out=$( "$cb" -4 -s -I -o /dev/null $opts $AUTOTUNE_CURL_OPT --local-port "$5" --connect-timeout $HM_TMO --max-time $(( HM_TMO + 1 )) \
		--resolve "$3:443:$4" -A "$UA" -w '%{time_appconnect} %{num_connects} %{http_code} %{time_total}' "https://$3/" 2>/dev/null )
	read -r t nc code tt <<-EOF
	$out
	EOF
	t=$( to_ms "${t:-0}" )
	[ "$t" -gt 0 ] 2>/dev/null || { [ -n "$code" ] && [ "$code" != 000 ] && t=$( to_ms "${tt:-0}" ); }
	case "$code" in 429) echo "$1 $2 limited 0" >> "$AT_DIR/hm.res";return ;; 4??|5??) echo "$1 $2 http$code 0" >> "$AT_DIR/hm.res";return ;; esac
	if [ "$t" -gt 0 ] 2>/dev/null; then echo "$1 $2 ok $t"
	elif [ "${nc:-0}" = 0 ]; then echo "$1 $2 notcp 0"
	else echo "$1 $2 silent 0"; fi >> $AT_DIR/hm.res
}

hm_stats()
{
	awk -v P="$1" -v MODE="$2" -v FC=$HM_FAILCOST -v IN=$AT_DIR/hm.in -v NN=$( grep -c . $AT_DIR/hm.nodes ) -v KIND=${HM_KIND:-hard} '
		function ptail(k, n,   j, c, s) {
			if (n <= 0) return 1
			c = 1; s = 0
			for (j = 0; j <= n; j++) { if (j >= k) s += c; c = c * (n - j) / (j + 1) }
			return s / 2 ^ n
		}
		FILENAME == IN { split($0, f, "|"); m++; role[f[1]] = f[3]; st[f[1]] = substr($0, length(f[1]) + length(f[2]) + length(f[3]) + 4)
		                 if (f[3] == "current") ref = f[1]; if (f[3] == "control") ctl = f[1]; next }
		{ if ($3=="limited") {limited++; next}; r = $1; i = $2; R[r] = 1; n[i]++; hs++
		  if ($3 == "ok") { ok[i]++; ms[i] += $4; if ($4 + 0 < 1000) fast[i]++; res[r, i] = 1; any[r] = 1 } else res[r, i] = 0 }
		END {
			if (limited && MODE!="stop") print "#limited|" P "|" limited
			if (ref == "") ref = ctl
			for (r in R) { rounds++; if (r in any) valid++ }
			stop = 0; worse = 1; nc = 0
			for (i = 1; i <= m; i++) {
				w = l = 0
				if (i != ref) for (r in R) {
					if (!((r SUBSEP i) in res) || !((r SUBSEP ref) in res)) continue
					a = ((r SUBSEP i) in res) ? res[r, i] : 0; b = ((r SUBSEP ref) in res) ? res[r, ref] : 0
					if (a && !b) w++; else if (b && !a) l++
				}
				pv = ptail(w > l ? w : l, w + l)
				if (role[i] == "cand") {
					nc++
					if (w > l && pv < 0.01) stop = 1
					if (!(l > w && pv < 0.05)) worse = 0
				}
				if (MODE != "stop") {
					t = n[i] + 0; o = ok[i] + 0; avg = o ? ms[i] / o : 0
					printf "#hardmix|%s|%d|%d|%d|%d|%d|%d|%d|%.4f|%s|%s\n", P, o, t, fast[i] + 0, avg, (t ? (t - o) * FC / t : FC) + avg, w, l, pv, role[i], st[i]
				}
			}
			if (MODE == "stop") { print ((stop || (nc && worse && role[ref] == "current")) ? "stop" : "go"); exit }
			printf "#hardmixr|%s|%d|%d|%d|%d|%s\n", P, rounds, valid, NN, hs, KIND
		}' $AT_DIR/hm.in $AT_DIR/hm.res
}

# Compare the current strategy and at most two confirmed candidates.
# Missing/ambiguous CDN responses never count as a failed strategy.
video_scores()
{
	awk -v F="$1" -v H="$2" '
		FILENAME==F {
			split($0,b,"|"); if(b[3]=="control") next; strat[b[1]]=substr($0,length(b[1])+length(b[2])+length(b[3])+4);next
		}
		FILENAME==H {
			m=split($0,b,"|"); if(b[1]=="#hardmix" && b[4]>0) {
				key=b[12];for(i=13;i<=m;i++) key=key "|" b[i]
				avail[key]=b[3]/b[4]
			}
			next
		}
		NF==6 {
			i=$1; n[i]++
			if($5=="changed") {changed[i]++;next}
			if($5=="limited") {limited[i]++;next}
			if($5=="timeout") {timeouts[i]++;next}
			if(($5!=0 && $5!="partial" && $5!=28) || $2<=0 || $4<=$3) {errors[i]++;next}
			v=$2*8/($4-$3)/1000000
			if(rate[i] && (v>rate[i]*2 || v*2<rate[i])) unstable[i]=1
			rate[i]+=v
			if(!$5 && $2==7500000) ok[i]++; else partial[i]++
			wait[i]+=$3; pressure[i]+=$6/200
		}
		END {for(i in strat) {
			if(n[i]!=2 || !(strat[i] in avail)) {
				printf "#vcheck|google|insufficient|%d|%d|%d|%d|%s\n",ok[i],partial[i],timeouts[i],errors[i]+changed[i],strat[i]
				continue
			}
			r=rate[i]/2; t=(wait[i]+5*timeouts[i])/2
			score=30*avail[strat[i]]+30*(r>12?1:r/12)+10*ok[i]+10/(1+t)+10*(1-pressure[i])
			quality=(limited[i]?"limited":changed[i]?"changed":errors[i]?"error":unstable[i]?"unstable":timeouts[i]?"timeout":partial[i]?"partial":"complete")
			printf "#vcheck|google|%s|%d|%d|%d|%d|%s\n",quality,ok[i],partial[i],timeouts[i],errors[i]+changed[i],strat[i]
			if(!changed[i] && !errors[i] && !unstable[i] && !timeouts[i] && ok[i]+partial[i]==2)
				printf "#video|google|%d|%.2f|%d|%.0f|%s\n",score,r,ok[i],1000*wait[i]/(ok[i]+partial[i]),strat[i]
		}}' "$1" "$2" "$3"
}

# Share the order with Lite. Only move comparable, verified Google rows.
video_order()
{
	awk -F'|' '
		function rest(i, v) {v=$i;while(++i<=NF)v=v "|" $i;return v}
		$1=="#endurance" && $3=="stall" {bad[rest(4)]=1}
		$1=="#video" {score[rest(7)]=$3+0}
		$1=="#confirmed" && $2=="google" {confirmed[rest(3)]=1}
		$1=="#sites" && $2=="google" {full[rest(5)]=($3>0 && $3==$4)}
		($1=="#browser" || $1=="#1620") && $2=="google" && $3!=$4 {bad[rest(5)]=1}
		$1=="#player" && $2=="google" && ($3!=$4 || $5!=$6) {bad[rest(7)]=1}
		$1=="#hardmix" && $2=="google" && $9>$8 && $10+0<0.05 {bad[rest(12)]=1}
		$1=="google" && $2>0 && $5!="baseline" {key[NR]=rest(6);current[NR]=($5=="current")}
		{line[NR]=$0}
		END {
			for(i=1;i<=NR;i++) if(i in key) {
				st=key[i]
				if(!(st in score) || !full[st] || bad[st] || st~/autottl=/ || (!confirmed[st] && !current[i])) continue
				slot[++n]=i; j=n
				while(j>1 && score[key[order[j-1]]]<score[st]) {order[j]=order[j-1];j--}
				order[j]=i
			}
			for(i=1;i<=n;i++) pick[slot[i]]=order[i]
			for(i=1;i<=NR;i++) print line[(i in pick)?pick[i]:i]
			if(n>1 && score[key[order[1]]]>score[key[order[2]]]) print "#vbest|google|" key[order[1]]
		}' "$1"
}

family_check()
{
	local profile=$1 host=$2 idx c role st ports family cb opts result
	case "$HM_PK" in quic) opts=--http3-only; cb=$CURLQ ;; *) opts=$TLSOPT; cb=$CURLT ;; esac
	while IFS='|' read -r idx c role st; do
		ports=$(awk -F'|' -v i="$idx" '$2==i {print $3;exit}' "$AT_DIR/hm.ports")
		[ -n "$ports" ] || continue
		for family in 4 6; do
			[ "$(date +%s)" -lt $((deadline+reserve)) ] || return 0
			result=$("$cb" "-$family" -s -I -o /dev/null $opts --local-port "$ports" --max-time 4 -A "$UA" -w '%{http_code}' "https://$host/" 2>/dev/null)
			case "$result" in
				2??|3??) result=ok ;;
				429) result=limited ;;
				000|'') result=unknown ;;
				*) result=http ;;
			esac
			echo "#family|$profile|$family|$result|$st" >> "$AT_DIR/notes"
		done
	done < "$AT_DIR/hm.in"
}

job_hardmix()
{
	local p q m nn rounds r gl tpl i c role st winner ports outcome
	[ "${AUTOTUNE_HARDMIX:-1}" = 0 ] && return 0
	[ -n "$AUTOTUNE_PROBE" ] && return 0
	for p in $( echo "$profiles" | tr ',' ' ' ); do
		[ -z "$AUTOTUNE_HARDMIX_PROFILES" ] || case " $AUTOTUNE_HARDMIX_PROFILES " in *" $p "*) ;; *) continue ;; esac
		HM_PK=$( awk -F'|' -v P="$p" '$1 == P { print $2; exit }' $AT_DIR/pdoms )
		[ -n "$HM_PK" ] && [ "$HM_PK" != voice ] && [ "$HM_PK" != vtls ] || continue
		HM_KIND=sites
		{ { [ -z "$PRE_ON" ] && grep -q "^$p|" $AT_DIR/hard 2>/dev/null; } || [ -n "$AUTOTUNE_HARDMIX_NODES" ]; } && HM_KIND=hard
		if ! fast_supported; then
			echo "NOTE: $p: this nfqws2 has no --filter-mark (zapret2 1.0.5+): no side by side check"
			continue
		fi
		[ $( date +%s ) -ge $(( deadline + reserve )) ] && { echo "NOTE: time limit reached: no side by side check of $p"; continue; }
		stage "side by side $p"
		hm_nodes $p > $AT_DIR/hm.nodes
		nn=$( grep -c . $AT_DIR/hm.nodes )
		[ "$nn" -gt 0 ] || { echo "NOTE: $p: no server to compare the finalists on: no side by side check"; continue; }
		hm_finalists $p
		[ "$( grep -c '|cand|' $AT_DIR/hm.in )" -gt 0 ] || { echo "NOTE: $p: no re-checked strategy opened every site: no side by side check"; continue; }
		m=$( grep -c . $AT_DIR/hm.in )
		rounds=$(( HM_MAX / m )); [ $rounds -gt $HM_PP ] && rounds=$HM_PP; [ $rounds -lt 6 ] && rounds=6
		gl=$( cfg_file_get_param $AT_ORIG NFQWS2_OPT | opt_tool split $p )
		tpl=$( echo "$gl" | sed -n 2p ); gl=$( echo "$gl" | sed -n 1p )
		awk -F'|' '{ print $1 "|" substr($0, length($1) + length($2) + length($3) + 4) }' $AT_DIR/hm.in > $AT_DIR/hm.opt
		if ! fast_valid "$( fast_opt "$gl" "$tpl" $AT_DIR/hm.opt )"; then
			echo "NOTE: $p: nfqws2 refused the finalists together ($( check_reason )): no side by side check"
			continue
		fi
		q=$(( AT_QBASE + 998 ))
		awk -F'|' -v B=$FAST_PLO -v PP=$HM_PP '{ a = B + ($1 - 1) * PP; print $2 "|" $1 "|" a "-" (a + PP - 1) }' $AT_DIR/hm.in > $AT_DIR/hm.ports
		fast_nft $q && fast_ports $AT_DIR/hm.ports || { echo "ERROR: cannot create the nft table"; nft_down; continue; }
		set -f
		start-stop-daemon -S -b -m -p $AT_DIR/nfq.hm.pid -x "$ZAPRET_BASE/nfq2/nfqws2" -- \
			$( sed "s/--qnum=[0-9]*/--qnum=$q/; s/--fwmark=[0-9a-fA-Fx]*/--fwmark=$TM/" $AT_DIR/fast.cmd )
		set +f
		if ! wait_queue $q $AT_DIR/nfq.hm.pid; then
			echo "ERROR: the test nfqws2 of the side by side check did not start"
			stop_instances; nft_down
			continue
		fi
		echo "side by side on $nn $( [ $HM_KIND = hard ] && echo "filtered servers" || echo "blocked sites" ) ($( awk '{ printf "%s%s", (NR > 1 ? ", " : ""), $1 }' $AT_DIR/hm.nodes )): $(( m - 1 )) strategies and no bypass, up to $rounds rounds"
		: > $AT_DIR/hm.res
		r=0
		while [ $r -lt $rounds ]; do
			r=$((r + 1))
			stage "side by side $p: round $r of up to $rounds"
			while IFS='|' read -r i c role st; do
				set -- $( sed -n "$(( (i + r) % nn + 1 ))p" $AT_DIR/hm.nodes )
				hm_one $r $i "$1" "$2" "$( awk -F'|' -v I=$i '$2 == I { print $3; exit }' $AT_DIR/hm.ports )" &
			done < $AT_DIR/hm.in
			wait
			if [ $r -ge 8 ] && [ "$( hm_stats $p stop )" = stop ]; then
				echo "  clear after $r rounds"
				break
			fi
			[ $r -lt $rounds ] && sleep $HM_PAUSE
		done
		# Compare both families on the same host and isolated port range.
		if [ -z "$AUTOTUNE_HARDMIX_NODES" ] && ip -6 route show default 2>/dev/null | grep -q default; then
			family_check "$p" "$(awk 'NR==1 {print $1}' "$AT_DIR/hm.nodes")"
		fi
		if [ "$p" = google ] && [ "${AUTOTUNE_VIDEO:-1}" = 1 ] && [ -z "$AUTOTUNE_HARDMIX_NODES" ] &&
			! grep -q reduced /tmp/zapret2.d/yt231.load 2>/dev/null &&
			[ $(( $(date +%s) + 55 )) -lt $((deadline + reserve)) ]; then
			awk -F'|' 'FILENAME==ARGV[1] {if($3=="current" || ($3=="cand" && ++n<=4)) pick[$1]=1;next}
				$2 in pick {print $2,$3}' "$AT_DIR/hm.in" "$AT_DIR/hm.ports" > "$AT_DIR/hm.video"
			stage "Google video transfer (up to 75 MB)"
			YT_DEADLINE=$((deadline+reserve)) "$EXE_DIR/diag.sh" _ytfinalists > "$AT_DIR/hm.rates"
		else
			: > "$AT_DIR/hm.rates"
			: > "$AT_DIR/hm.video"
		fi
		hm_stats $p > $AT_DIR/hm.notes
		if [ -s "$AT_DIR/hm.video" ]; then
			video_scores "$AT_DIR/hm.in" "$AT_DIR/hm.notes" "$AT_DIR/hm.rates" > "$AT_DIR/hm.scores"
			cat "$AT_DIR/hm.scores" >> "$AT_DIR/notes"
			# Use a single bounded stream on the leading finalist while its queue is active.
			winner=$(grep '^#video|' "$AT_DIR/hm.scores" | sort -t'|' -k3,3nr | head -n1 | cut -d'|' -f7-)
			if [ -n "$winner" ] && [ $(( $(date +%s) + 70 )) -lt $((deadline+reserve)) ]; then
				i=$(awk -F'|' -v st="$winner" '{s=$4;for(j=5;j<=NF;j++)s=s "|" $j;if(s==st){print $1;exit}}' "$AT_DIR/hm.in")
				ports=$(awk -v i="$i" '$1==i {print $2;exit}' "$AT_DIR/hm.video")
				stage "Google video stability (60 s, up to 30 MB)"
				outcome=$(YT_DEADLINE=$((deadline+reserve)) YT_LONG="$ports" "$EXE_DIR/diag.sh" _ytfinalists)
				echo "#endurance|google|${outcome:-unknown}|$winner" >> "$AT_DIR/notes"
			fi
		fi
		stop_instances
		nft_down
		cat $AT_DIR/hm.notes >> $AT_DIR/notes
		awk -F'|' '
			$1 == "#hardmixr" { printf "  %d rounds (%d with an answer), %d servers, %d handshakes\n", $3, $4, $5, $6; next }
			{ s = $12; for (i = 13; i <= NF; i++) s = s "|" $i
			  printf "  %-7s %d/%d through, %d within 1 s, expected delay %.1f s", $11, $3, $4, $5, $7 / 1000
			  if ($11 != "current") printf ", against the one in use +%d -%d (luck %.2f)", $8, $9, $10
			  printf "  %s\n", s }' $AT_DIR/hm.notes
	done
	write_results
	return 0
}

job_drift()
{
	local p c b a
	[ "${AUTOTUNE_DRIFT:-1}" = 0 ] && return 0
	for p in $( echo "$profiles" | tr ',' ' ' ); do
		[ $( date +%s ) -ge $(( deadline + reserve )) ] && break
		c=$( awk -F'|' -v P="$p" '$2 == P && $5 == "current" { print $1; exit }' $AT_DIR/queue )
		[ -n "$c" ] && grep -qx "$c" $AT_DIR/confirmed 2>/dev/null ||
			c=$( awk -F'|' -v P="$p" -v C=$AT_DIR/confirmed 'BEGIN { while ((getline l < C) > 0) cf[l] = 1 } $2 == P && ($1 in cf) { print $1; exit }' $AT_DIR/queue )
		[ -n "$c" ] && [ -f $AT_DIR/probe.$c ] && [ -f $AT_DIR/cmd.$c ] || continue
		b=$( score $c "$( awk -F'|' -v P="$p" '$1 == P { print $2 }' $AT_DIR/excl )" )
		cp -f $AT_DIR/probe.$c $AT_DIR/drift.keep
		[ -n "$AUTOTUNE_DRIFT_HOOK" ] && $AUTOTUNE_DRIFT_HOOK
		( WITH1620=; WITHBRW=; WITHPLAY=; run_batch "once more at the end (did the filter change?)" "$rep2" $c ) || { mv -f $AT_DIR/drift.keep $AT_DIR/probe.$c; continue; }
		a=$( score $c "$( awk -F'|' -v P="$p" '$1 == P { print $2 }' $AT_DIR/excl )" )
		mv -f $AT_DIR/drift.keep $AT_DIR/probe.$c
		set -- $b $a
		echo "#drift|$p|$1|$2|$4|$5" >> $AT_DIR/notes
		if [ "$2" -gt 0 ] && [ "$5" -gt 0 ] && [ $(( $1 * $5 - $4 * $2 )) -ge $(( $2 * $5 / 4 )) ] && [ $(( $1 * $5 / $2 - $4 )) -ge 2 ]; then
			echo "NOTE: $p: the filter changed during the run - the same strategy opened $1 of $2 attempts at its check and $4 of $5 now: the ranking mixes two states, run again later"
		fi
	done
	write_results
	return 0
}

compute_excl()
{
	local profiles=$1 p bn open doms excl nd no
	: > $AT_DIR/excl
	for p in $( echo "$profiles" | tr ',' ' ' ); do
		bn=$( awk -F'|' -v P="$p" '$2 == P && $5 == "baseline" { print $1; exit }' $AT_DIR/queue )
		[ -n "$bn" ] || continue
		open=$( awk '$1 !~ /^cdn:/ { t[$1]++; if ($2 == "ok") o[$1]++ } END { for (d in t) if (o[d] * 2 > t[d]) print d }' \
			$AT_DIR/probe.$bn 2>/dev/null | sort | tr '\n' ' ' )
		open=$( echo $open )
		doms=$( awk -F'|' -v N="$bn" '$1 == N { print $4 }' $AT_DIR/queue | tr ',' '\n' | grep -v '^cdn:' | tr '\n' ' ' )
		excl=$open
		if [ -n "$open" ]; then
			set -- $doms; nd=$#
			set -- $open; no=$#
			if [ $no -ge $nd ]; then
				echo "NOTE: $p: every domain opens without zapret2 - choose blocked domains; all of them are counted"
				echo "#allopen|$p|$open" >> $AT_DIR/notes
				excl=
			else
				echo "NOTE: $p: open without zapret2, not counted: $open"
				echo "#open|$p|$open" >> $AT_DIR/notes
			fi
		fi
		echo "$p|$excl" >> $AT_DIR/excl
		for d in $AUTOTUNE_HARD_LIST; do grep -qxF "$d" $AT_DIR/hard 2>/dev/null || echo "$d" >> $AT_DIR/hard; done
		open=$( awk -F'|' -v P="$p" '$1 == P && !s[$2]++ { printf "%s%s", (n++ ? "," : ""), $2 }' $AT_DIR/hard 2>/dev/null )
		if [ -n "$open" ]; then
			echo "NOTE: $p: no answer without bypass even under the name $HARD_SNI (the address is filtered, counted apart): $open"
			echo "#hard|$p|$open" >> $AT_DIR/notes
		fi
		open=$( for d in $doms; do is_ispcache "$d" && printf '%s,' "$d"; done )
		if [ -n "$open" ]; then
			echo "NOTE: $p: video servers of the provider (its YouTube cache): only whether TLS opens counts - their slow first answer for a video not in the cache is the server, no strategy changes it: ${open%,}"
			echo "#ispcache|$p|${open%,}" >> $AT_DIR/notes
		fi
	done
}

write_results()
{
	local f
	[ -f $AT_DIR/queue ] || return 0
	for f in excl cdn.thr confirmed notes hard stuck dns; do [ -f $AT_DIR/$f ] || : > $AT_DIR/$f; done
	: > $AT_RES.n
	touch $AT_DIR/probes.all
	awk -F'|' -v DIR="$AT_DIR" -v OUT="$AT_RES.n" -v FAILMAX=${AUTOTUNE_FAILMAX:-50} '
		function load(c,   pf, l, n, r) {
			pf = DIR "/probe." c; r = (getline l < pf)
			if (r < 0) return (c in pl) ? split(pl[c], L, "\n") : -1
			n = 0
			while (r > 0) { L[++n] = l; r = (getline l < pf) }
			close(pf)
			return n
		}
		BEGIN { PA = DIR "/probes.all"
		        while ((getline l < PA) > 0) { i = index(l, " "); c = substr(l, 1, i - 1)
		          if (c in pl) pl[c] = pl[c] "\n" substr(l, i + 1); else pl[c] = substr(l, i + 1) }
		        close(PA) }
		FILENAME == DIR "/excl"    { n = split($2, a, " "); for (i = 1; i <= n; i++) ex[$1 SUBSEP a[i]] = 1; next }
		FILENAME == DIR "/queue" && PASS != 2 {
			if ($5 == "baseline") next
			delete seen
			m = load($1)
			for (j = 1; j <= m; j++) {
				split(L[j], w, " ")
				if (w[1] ~ /^cdn:/ || w[2]=="limited") continue
				if (!(w[1] in seen)) { seen[w[1]] = 1; tried[$2 SUBSEP w[1]]++ }
				if (w[2] == "ok") succ[$2 SUBSEP w[1]]++
			}
			next
		}
		FILENAME == DIR "/cdn.thr" { split($0, f, " "); thr[f[1]] = f[2]; next }
		FILENAME == DIR "/hard"    { hd[$1 SUBSEP $2] = 1; hp[$1] = 1; next }
		FILENAME == DIR "/stuck"   { dead[$1 SUBSEP $2] = 1; next }
		FILENAME == DIR "/confirmed" { cf[$1] = 1; next }
		{
			c = $1; p = $2; src = $5; s = $6
			for (i = 7; i <= NF; i++) s = s "|" $i
			m = load(c)
			if (m < 0) next
			ok = t = sum = throttled = 0
			delete att; delete okd
			for (j = 1; j <= m; j++) {
				split(L[j], w, " ")
				if (w[2]=="limited") {limited[p]++; throttled=1; continue}
				if (!((p SUBSEP w[1]) in ex)) {
					if (w[1] ~ /^cdn:/) {
						if (w[1] in thr) { t++; if (w[2] == "ok" && w[4] + 0 >= thr[w[1]]) { ok++; sum += w[3] } }
					} else {
						t++; att[w[1]]++; if (w[2] == "ok") { ok++; sum += w[3]; okd[w[1]]++ }
					}
				}
			}
			if (throttled && src!="baseline") print "#throttle|" p "|" s > OUT
			if (ok == 0 && src != "baseline" && src != "current" && ++nfail[p] > FAILMAX + 0) next
			ns = no = nh = noh = 0; od = ""
			nd = split($4, dl, ",")
			for (i = 1; i <= nd; i++) {
				if (dl[i] ~ /^cdn:/ || ((p SUBSEP dl[i]) in ex)) continue
				if (tried[p SUBSEP dl[i]] >= 3 && !succ[p SUBSEP dl[i]]) dead[p SUBSEP dl[i]] = 1
				if ((p SUBSEP dl[i]) in dead) continue
				op = (att[dl[i]] > 0 && okd[dl[i]] == att[dl[i]])
				if (op) od = od (od == "" ? "" : ",") dl[i]
				if ((p SUBSEP dl[i]) in hd) { nh++; if (op) noh++; continue }
				ns++
				if (op) no++
			}
			if (!ns) { ns = nh; no = noh }
			print "#sites|" p "|" no "|" ns "|" s > OUT
			if (no) print "#doms|" p "|" od "|" s > OUT
			if (p in hp) {
				ha = ho = 0
				for (d in att) if (((p SUBSEP d) in hd) && !((p SUBSEP d) in dead)) { ha += att[d]; ho += okd[d] }
				if (ha) print "#hardn|" p "|" ho "|" ha "|" s > OUT
			}
			k = (c in cf) ? 0 : 1
			if (!k) print "#confirmed|" p "|" s > OUT
			f16 = 0
			tf = DIR "/t1620." c
			r = (getline l < tf)
			if (r >= 0) {
				pa = fr = 0
				while (r > 0) { split(l, w, " "); if (w[2] == "pass") pa++; if (w[2] == "freeze") fr++; r = (getline l < tf) }
				close(tf)
				print "#1620|" p "|" pa "|" pa + fr "|" s > OUT
				if (fr) f16 = 1
			}
			fb = 0
			tf = DIR "/brw." c
			r = (getline l < tf)
			if (r >= 0) {
				pa = fr = 0
				while (r > 0) { split(l, w, " "); if (w[2] == "pass") pa++; else fr++; r = (getline l < tf) }
				close(tf)
				if (pa + fr) print "#browser|" p "|" pa "|" pa + fr "|" s > OUT
				if (fr) fb = 1
			}
			fp = 0
			tf = DIR "/play." c
			r = (getline l < tf)
			if (r >= 0) {
				bp = bn = hpa = hn = 0
				while (r > 0) {
					split(l, w, " ")
					if (w[1] == "burst") { bn++; if (w[3] == "pass") bp++ }
					else if (w[3] != "skip") { hn++; if (w[3] == "pass") hpa++ }
					r = (getline l < tf)
				}
				close(tf)
				if (bn + hn) print "#player|" p "|" bp "|" bn "|" hpa "|" hn "|" s > OUT
				if (bp < bn || hpa < hn) fp = 1
			}
			fk = (s ~ /--lua-desync=(fake|fakedsplit|fakeddisorder|hostfakesplit|syndata|rst)([: ]|$)/) ? 1 : 0
			printf "%d%d%04d|%d%d%d|%d|%s|%d|%d|%d|%s|%s\n", (p == "google" && src != "current" && s ~ /autottl=/), k, 9999 - no, fb, fp, f16, fk, p, ok, t, (ok ? sum / ok : 0), src, s
		}
		END { for (k in limited) print "#limited|" k "|" limited[k] > OUT
		      for (k in dead) { split(k, kk, SUBSEP); print "#dead|" kk[1] "|" kk[2] > OUT }
		      for (k in nfail) print "#nfail|" k "|" nfail[k] > OUT }' \
		$AT_DIR/excl $AT_DIR/cdn.thr $AT_DIR/hard $AT_DIR/stuck $AT_DIR/confirmed $AT_DIR/queue PASS=2 $AT_DIR/queue > $AT_RES.r
	awk -F'|' '{ printf "%s %s %s %06d %s %09d\t%s\n", $4, $1, $2, 999999 - $5, $3, ($5 > 0 ? $7 : 999999999), substr($0, length($1) + length($2) + length($3) + 4) }' $AT_RES.r |
		sort | cut -f2- > $AT_RES.s
	cat $AT_DIR/notes $AT_DIR/dns $AT_RES.n >> $AT_RES.s
	if grep -q '^#video|google|' "$AT_RES.s"; then
		video_order "$AT_RES.s" > "$AT_RES.ordered" && mv "$AT_RES.ordered" "$AT_RES.s"
	fi
	mv -f $AT_RES.s $AT_RES
	rm -f $AT_RES.r $AT_RES.n
}

found_by_blockcheck()
{
	awk '
		match($0, /^\[bc-[a-z]+\] /) {
			p = substr($0, 5, RLENGTH - 6); l = substr($0, RLENGTH + 1)
			if (l ~ /^- curl_test/) { cur[p] = l; next }
			if (l ~ /!!!!! AVAILABLE !!!!!/ && cur[p] != "") {
				s = cur[p]; sub(/^.* : [^ ]*nfqws2 /, "", s); cur[p] = ""
				if (!seen[p, s]++) print "#found|" p "|" s
				next
			}
			if (l ~ /UNAVAILABLE/) cur[p] = ""
		}' $AT_LOG
}

job_env()
{
	export OPT_NOMARK=1
	SKG=
	if [ "$( id -g )" = "$AT_GID" ]; then
		SKG="meta skgid $AT_GID "
	else
		echo "NOTE: not running with group $AT_GID: the probes are told apart by their local ports only"
	fi
	[ "$limit" = 0 ] && limit=$(( 30 * 86400 ))

	mkdir -p $AT_DIR
	chmod 755 $AT_DIR
	: > $AT_RES
	cp -f "$ZAPRET_CONFIG" $AT_ORIG || { echo "cannot read the config"; return 1; }
	DM=$( cfg_file_get_param $AT_ORIG DESYNC_MARK ); DM=${DM:-0x40000000}
	PTO=$( cfg_file_get_param $AT_ORIG NFQWS2_TCP_PKT_OUT ); PTO=${PTO:-20}
	PTI=$( cfg_file_get_param $AT_ORIG NFQWS2_TCP_PKT_IN );  PTI=${PTI:-10}
	PUO=$( cfg_file_get_param $AT_ORIG NFQWS2_UDP_PKT_OUT ); PUO=${PUO:-5}
	PUI=$( cfg_file_get_param $AT_ORIG NFQWS2_UDP_PKT_IN );  PUI=${PUI:-3}
	[ "$PTI" -ge 1 ] 2>/dev/null || PTI=1
	[ "$PUI" -ge 1 ] 2>/dev/null || PUI=1
	h3=1; curl_has_http3 || h3=0
	[ $h3 = 1 ] && [ "$CURLQ" != curl ] && [ -z "$AUTOTUNE_PROBE" ] && echo "NOTE: HTTP/3 probes with the downloaded curl ($CURLQ)"
	TLSOPT=--tlsv1.3
	if ! curl_has_tls13; then
		if [ -x "$CURL_H3_BIN" ]; then
			CURLT=$CURL_H3_BIN
			echo "NOTE: curl on this router has no TLS 1.3 (mbedTLS 2.x): TLS probes with the downloaded curl ($CURLT)"
		else
			TLSOPT=--tlsv1.2
			echo "NOTE: curl on this router has no TLS 1.3 (mbedTLS 2.x): candidates are measured with TLS 1.2, where DPI can also block on the server certificate"
		fi
	fi
	return 0
}

pre_doms()
{
	case $1 in
		tls)    doms=$dtls;  kind=tls ;;
		google) doms=$dgoo;  kind=tls ;;
		quic)   doms=$dquic; kind=quic ;;
		*)      doms=$( echo "$AUTOTUNE_CUSTOM" | tr '+' '\n' | sed -n "s/^$1://p" | head -n 1 )
		        kind=$( cfg_file_get_param $AT_ORIG NFQWS2_OPT | opt_tool kind $1 ) ;;
	esac
	[ -n "$doms" ] && [ -n "$kind" ]
}

pre_set()
{
	case $1 in
		tls)    dtls=$2 ;;
		google) dgoo=$2 ;;
		*)      AUTOTUNE_CUSTOM=$( echo "$AUTOTUNE_CUSTOM" | tr '+' '\n' | awk -F: -v P="$1" -v D="$2" '
		            $1 == P { $0 = P ":" D } { printf "%s%s", (NR > 1 ? "+" : ""), $0 }' ) ;;
	esac
}

# Re-test address failures on the isolated precheck path before discarding
# profiles. Only pin validated TLS endpoints for this run, never change DNS.
pre_dns_retry()
{
	local names host addr
	: > "$AT_DIR/recovered"
	[ "${AUTOTUNE_DNS:-1}" != 0 ] && [ "${AUTOTUNE_DNS_FIX:-1}" != 0 ] || return 0
	names=$(awk -F'|' '$1=="#pre" && $9=="addr" && !s[$2]++ {print $2}' "$AT_DIR/pre.raw" | head -n 8 | awk '{printf "%s%s",((NR>1)?",":""),$0}')
	[ -n "$names" ] || return 0
	"$EXE_DIR/diag.sh" dnsv "$names" 2>/dev/null |
		awk -F'|' '$2=="spoof" || $2=="nodns" || $2=="stub" {
			split($4,a,","); if(a[1]~/^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ && a[1]!=$3) print $1 "|" a[1]
		}' > "$AT_DIR/pre.map"
	[ -s "$AT_DIR/pre.map" ] || return 0
	names=$(cut -d'|' -f1 "$AT_DIR/pre.map" | awk '{printf "%s%s",((NR>1)?",":""),$0}')
	DIAG_PRE_MAP="$AT_DIR/pre.map" DIAG_NEUTRAL_SNI="${DIAG_NEUTRAL_SNI:-$HARD_SNI}" \
		DIAG_CURL_OPT="${DIAG_CURL_OPT:-$AUTOTUNE_CURL_OPT}" DIAG_TMO="${DIAG_TMO:-$AT_TMO}" \
		"$EXE_DIR/diag.sh" precheck "$names" > "$AT_DIR/pre.retry" 2>/dev/null
	grep -q '^#prectl|ok|' "$AT_DIR/pre.retry" || return 0
	awk -F'|' -v out="$AT_DIR/recovered" '
		FILENAME==ARGV[1] {map[$1]=$2; next}
		FILENAME==ARGV[2] {
			if($1=="#pre" && $3==map[$2] && ($9=="open" || $9=="name" || $9=="loss")) ok[$2]=$0
			next
		}
		$1=="#pre" && $9=="addr" && ($2 in ok) {print $2 "|" map[$2] >out; print ok[$2]; next}
		{print}' "$AT_DIR/pre.map" "$AT_DIR/pre.retry" "$AT_DIR/pre.raw" > "$AT_DIR/pre.new" &&
		mv "$AT_DIR/pre.new" "$AT_DIR/pre.raw"
	while IFS='|' read -r host addr; do
		echo "DNS recheck: $host reachable at $addr, restored for this run"
	done < "$AT_DIR/recovered"
}

job_pre()
{
	local p all= ytp= keep yt l
	PRE_ON=
	: > "$AT_DIR/recovered"
	: > $AT_DIR/pre
	[ "${AUTOTUNE_PRE:-1}" = 0 ] && return 0
	[ -n "$AUTOTUNE_PROBE" ] && return 0
	[ -x "$EXE_DIR/diag.sh" ] || return 0
	for p in $( echo "$profiles" | tr ',' ' ' ); do
		pre_doms $p && [ "$kind" = tls ] || continue
		all="$all,$doms"
		echo "$doms" | tr ',' '\n' | sed 's#/.*##' | grep -qE "$YT_RE" || continue
		[ -z "$ytp" ] || [ $p = google ] && ytp=$p
	done
	[ -n "$all" ] || return 0
	stage "check without zapret2"
	echo "Before the run: every domain without zapret2, isolated (the running zapret2 keeps working for the network)$( [ -n "$ytp" ] && [ "${AUTOTUNE_GVADD:-1}" != 0 ] && echo "; the YouTube video servers for profile $ytp too" )"
	DIAG_NEUTRAL_SNI=${DIAG_NEUTRAL_SNI:-$HARD_SNI} DIAG_CURL_OPT=${DIAG_CURL_OPT:-$AUTOTUNE_CURL_OPT} DIAG_TMO=${DIAG_TMO:-$AT_TMO} \
		"$EXE_DIR/diag.sh" precheck "${all#,}" $( [ -n "$ytp" ] && [ "${AUTOTUNE_GVADD:-1}" != 0 ] && echo youtube ) > $AT_DIR/pre.raw 2>&1
	if [ -n "$ytp" ]; then
		echo "YouTube: the provider's cache and Google's servers on the same videos, from the router (shown only: the devices' modes of the cache switch decide)"
		DIAG_CURL_OPT=${DIAG_CURL_OPT:-$AUTOTUNE_CURL_OPT} "$EXE_DIR/diag.sh" skipcache measure switch autotune > $AT_DIR/sc.raw 2>&1
		grep -v '^#' $AT_DIR/sc.raw
		grep '^#sc' $AT_DIR/sc.raw | head -n 1 >> $AT_DIR/pre
	fi
	grep '^#prectl|' $AT_DIR/pre.raw | head -n 1 >> $AT_DIR/pre
	if ! grep -q '^#prectl|ok|' $AT_DIR/pre.raw; then
		echo "NOTE: the check without zapret2 does not work on this router ($( grep '^#prectl|' $AT_DIR/pre.raw | head -n 1 )): nothing is taken out of the run"
		return 0
	fi
	pre_dns_retry
	PRE_ON=1
	awk -F'|' '$1 == "#pre" { printf "  %-34s %-15s own name %d/%d, %s %d/%d (silent %d) = %s\n", $2, $3, $4, $5, N, $6, $8, $7, $9 }
		$1 == "#pre-yt" { printf "  %-40s %-15s %-6s own name %d/%d, %s %d/%d (silent %d) = %s\n", $2, $3, $4, $5, $6, N, $7, $9, $8, $10 }' \
		N="${AUTOTUNE_NEUTRAL_SNI:-iana.org}" $AT_DIR/pre.raw
	for p in $( echo "$profiles" | tr ',' ' ' ); do
		pre_doms $p && [ "$kind" = tls ] || continue
		awk -F'|' -v P="$p" -v D="$doms" '
			$1 == "#pre" { c[$2] = $9 }
			END {
				n = split(D, a, ",")
				for (i = 1; i <= n; i++) {
					d = a[i]; if (d == "") continue
					h = d; sub(/\/.*/, "", h)
					k = "-"; if (h in c) k = c[h]
					if (k != "addr" && k != "proxy") keep = keep (keep == "" ? "" : ",") d
					if (k in cl) cl[k] = cl[k] "," d; else cl[k] = d
				}
				for (k in cl) print "#pre|" P "|" k "|" cl[k]
				print "keep|" keep
			}' $AT_DIR/pre.raw > $AT_DIR/pre.p
		keep=$( sed -n 's/^keep|//p' $AT_DIR/pre.p )
		grep '^#pre|' $AT_DIR/pre.p >> $AT_DIR/pre
		l=$( awk -F'|' '$3 == "addr" { print $4 }' $AT_DIR/pre.p )
		[ -n "$l" ] && echo "NOTE: $p: filtered by address (silent without zapret2 under any name): taken out of the run, not probed: $l"
		l=$( awk -F'|' '$3 == "proxy" { print $4 }' $AT_DIR/pre.p )
		[ -n "$l" ] && echo "NOTE: $p: an address of a proxy on the router (its traffic does not go through zapret2): taken out of the run: $l"
		l=$( awk -F'|' '$3 == "name" { print $4 }' $AT_DIR/pre.p )
		[ -n "$l" ] && echo "NOTE: $p: blocked by name - what the run selects for: $l"
		if [ "$p" = "$ytp" ]; then
			yt=$( awk -F'|' '$1 == "#pre-yt" && $10 != "addr" && $10 != "open" { printf "%s%s", (n++ ? "," : ""), $2 }' $AT_DIR/pre.raw )
			l=$( awk -F'|' '$1 == "#pre-yt" && $10 == "addr" { printf "%s%s", (n++ ? "," : ""), $2 }' $AT_DIR/pre.raw )
			[ -n "$yt" ] && { echo "#pre-yt|$p|added|$yt" >> $AT_DIR/pre; echo "NOTE: $p: YouTube video servers added to the run: $yt"; }
			[ -n "$l" ] && { echo "#pre-yt|$p|addr|$l" >> $AT_DIR/pre; echo "NOTE: $p: YouTube video servers filtered by address, not probed: $l"; }
			l=$( awk -F'|' '$1 == "#pre-yt" && $10 == "open" { printf "%s%s", (n++ ? "," : ""), $2 }' $AT_DIR/pre.raw )
			[ -n "$l" ] && echo "#pre-yt|$p|open|$l" >> $AT_DIR/pre
			if [ -n "$yt" ]; then
				keep=$( echo "$keep,$yt" | tr ',' '\n' | awk 'NF && !s[$0]++' | tr '\n' ',' ); keep=${keep%,}; keep=${keep#,}
			fi
		fi
		if [ -z "$keep" ]; then
			echo "NOTE: $p: no domain left that a strategy could open: the profile is skipped"
			echo "#pre|$p|skipped|" >> $AT_DIR/pre
			profiles=$( echo ",$profiles," | sed "s/,$p,/,/; s/^,//; s/,\$//" )
			continue
		fi
		pre_set $p "$keep"
	done
	return 0
}

job_queue()
{
	: > $AT_DIR/queue
	: > $AT_DIR/pending
	: > $AT_DIR/pdoms
	: > $AT_DIR/vsrv
	for p in $( echo "$profiles" | tr ',' ' ' ); do
		case $p in
			tls)    doms=$dtls;  kind=tls;  test=curl_test_https_tls13 ;;
			google) doms=$dgoo;  kind=tls;  test=curl_test_https_tls13 ;;
			quic)   doms=$dquic; kind=quic; test=curl_test_http3 ;;
			voice)  kind=voice; test=-
			        voice_ok || { echo "NOTE: the Discord voice check needs the ucode socket module (Strategy tools install it from the package; OpenWrt 24.10 and newer): skipped"; continue; }
			        doms=$( voice_targets ) ;;
			vtls)   kind=vtls; test=-
			        doms=$( vtls_targets )
			        [ -n "$doms" ] || { echo "NOTE: no voice server of Discord took a TCP connection on 2053: the voice gateway (TLS) is skipped"; continue; }
			        doms=$( vtls_control "$doms" )
			        [ -n "$doms" ] || { echo "NOTE: vtls: skipped - the voice gateway does not answer the probe even without the name the DPI looks for: not the DPI, the probe or the way out of the router (the codes above)"; continue; } ;;
			*)      doms=$( echo "$AUTOTUNE_CUSTOM" | tr '+' '\n' | sed -n "s/^$p://p" | head -n 1 )
			        kind=$( cfg_file_get_param $AT_ORIG NFQWS2_OPT | opt_tool kind $p )
			        [ -n "$kind" ] && [ -n "$doms" ] || { echo "NOTE: profile $p is not in NFQWS2_OPT any more, skipped"; continue; }
			        test=curl_test_https_tls13; [ "$kind" = quic ] && test=curl_test_http3 ;;
		esac
		first=${doms%%,*}
		if [ "$kind" = quic ] && [ $h3 = 0 ]; then
			echo "NOTE: curl on this router has no HTTP/3: the QUIC profile cannot be measured (Strategy tools: \"Download curl with HTTP/3\")"
			continue
		fi
		cur=$( cfg_file_get_param $AT_ORIG NFQWS2_OPT | opt_tool actions $p )
		if [ $? != 0 ]; then
			echo "NOTE: no $p profile in NFQWS2_OPT, skipped"
			continue
		fi
		: > $AT_DIR/cand
		echo "baseline|$( baseline_actions $kind )" >> $AT_DIR/cand
		ck=$kind; [ "$kind" = vtls ] && ck=tls
		[ -n "$cur" ] && echo "current|$cur" >> $AT_DIR/cand
		case "$srcmode" in blockcheck|both) bc_candidates $ck $lvl >> $AT_DIR/cand ;; esac
		[ "$kind" = vtls ] && builtin_candidates vtls | sed 's/^/builtin|/' >> $AT_DIR/cand
		case "$srcmode" in
			catalog|both)   cat_of $kind $lvl all >> $AT_DIR/cand ;;
			catalog-plugin) cat_of $kind $lvl plugin >> $AT_DIR/cand ;;
			catalog-ext)    cat_of $kind $lvl ext >> $AT_DIR/cand ;;
			*)              builtin_candidates $( case $p in p[0-9]*) echo $kind ;; *) echo $p ;; esac ) | sed 's/^/builtin|/' >> $AT_DIR/cand ;;
		esac
		[ "$p" = tls ] && [ "$cdn" != "-" ] && doms="$doms,$( echo "$cdn" | sed 's/[^,][^,]*/cdn:&/g' )"
		echo "$p|$kind|$doms" >> $AT_DIR/pdoms
		strat_fix 1 < $AT_DIR/cand |
			awk -F'|' -v P="$p" -v K="$kind" -v D="$doms" '!seen[$2]++ { print P "|" K "|" D "|" $0 }' >> $AT_DIR/pending
	done
}

job_baselines()
{
	n=0
	total=$( wc -l < $AT_DIR/pending )
	reserve=$(( limit / 5 )); [ $reserve -lt 120 ] && reserve=120; [ $reserve -gt 900 ] && reserve=900
	deadline=$(( $( date +%s ) + limit - reserve ))
	[ -n "$started" ] && deadline=$(( started + limit - reserve ))

	grep '^[^|]*|[^|]*|[^|]*|baseline|' $AT_DIR/pending > $AT_DIR/pending.b
	exec 3< $AT_DIR/pending.b
	while IFS= read -r line <&3; do
		prepare "$line" && run_batch "baseline (no bypass)" "$rep" $n
	done
	exec 3<&-
	: > $AT_DIR/cdn.thr
	for c in $( awk -F'|' '$5 == "baseline" { print $1 }' $AT_DIR/queue ); do
		awk '$1 ~ /^cdn:/ && $2 == "ok" { s[$1] += $4; n[$1]++ } END { for (u in s) printf "%s %d\n", u, s[u] / n[u] / 2 }' \
			$AT_DIR/probe.$c >> $AT_DIR/cdn.thr 2>/dev/null
	done
	[ -s $AT_DIR/cdn.thr ] && echo "CDN speed thresholds (half of the speed without bypass): $( awk '{ printf "%s %d KB/s  ", substr($1, 5), $2 / 1024 }' $AT_DIR/cdn.thr )"
	: > $AT_DIR/notes
	compute_excl "$profiles"
	[ -s $AT_DIR/pre ] && cat $AT_DIR/pre >> $AT_DIR/notes
	[ -s $AT_DIR/vsrv ] && cat $AT_DIR/vsrv >> $AT_DIR/notes
	touch $AT_DIR/pending.bc
	awk -F'|' 'FILENAME == Q { done[$2 "|" $6] = 1; next }
		$4 != "baseline" { s = $5; for (i = 6; i <= NF; i++) s = s "|" $i; if (!(($1 "|" s) in done)) { done[$1 "|" s] = 1; print } }' \
		Q=$AT_DIR/queue $AT_DIR/queue $AT_DIR/pending.bc $AT_DIR/pending > $AT_DIR/pending.c
	total=$(( n + $( grep -c . $AT_DIR/pending.c ) ))
}

job_confirm_prepare()
{
	rep2=$rep; [ $rep2 -lt 3 ] && rep2=3
	: > $AT_DIR/confirmed
	brw_enable
	play_enable
	WITH1620=
	if echo ",$profiles," | grep -q ',tls,' && { [ -z "$AUTOTUNE_PROBE" ] || [ -n "${AUTOTUNE_1620_HOSTS+x}" ]; }; then
		stage "TCP 16-20 test hosts"
		if t1620_prepare; then
			WITH1620=1
			echo "TCP 16-20 check on: $( cat $AT_DIR/t1620.hosts | tr '\n' ' ' )"
		else
			echo "NOTE: no TCP 16-20 test host answers, the check is skipped"
		fi
	fi
}

job_fast()
{
	: > $AT_DIR/confirmed
	fast_limits
	echo "#fast|$FAST_G" >> $AT_DIR/notes
	fast_scan
	job_confirm_prepare
	fast_check
}

job_seq()
{
	batch=; k=0; tried=0; cut=0
	exec 3< $AT_DIR/pending.c
	while IFS= read -r line <&3; do
		if [ $( date +%s ) -ge $deadline ]; then
			cut=1
			break
		fi
		tried=$((tried + 1))
		prepare "$line" || continue
		if [ "$par" -le 1 ]; then
			screen_measure $n
			consolidate $n
			continue
		fi
		batch="$batch $n"; k=$((k + 1))
		if [ $k -ge "$par" ]; then
			run_batch "candidates" "$rep" $batch
			consolidate $batch
			batch=; k=0
		fi
	done
	exec 3<&-
	[ -n "$batch" ] && run_batch "candidates" "$rep" $batch && consolidate $batch
	total=$( grep -c . $AT_DIR/pending.c )
	if [ $cut = 1 ]; then
		echo "NOTE: time limit of the first pass reached: $tried of $total candidates tried, the rest is left out"
	else
		echo "NOTE: all $total candidates tried"
	fi
}

job_recheck()
{
	job_confirm_prepare
	for p in $( echo "$profiles" | tr ',' ' ' ); do
		excl=$( awk -F'|' -v P="$p" '$1 == P { print $2 }' $AT_DIR/excl )
		write_results
		ranked $p any | head -n $( conf_of $p ) > $AT_DIR/top
		c=$( awk -F'|' -v P="$p" '$2 == P && $5 == "current" { print $1 }' $AT_DIR/queue )
		[ -n "$c" ] && ! grep -qx "$c" $AT_DIR/top && echo $c >> $AT_DIR/top
		for c in $( cat $AT_DIR/top ); do
			run_batch "re-check alone" "$rep2" $c || break
			echo $c >> $AT_DIR/confirmed
		done
	done
}

job_dns()
{
	local all rsv
	: > $AT_DIR/dns; : > $AT_DIR/resolve
	[ "${AUTOTUNE_DNS:-1}" = 0 ] && return 0
	# Check the DNS of address-filtered hosts too. A bad DNS answer can
	# itself explain why the neutral precheck could not reach that address.
	all=$( awk -F'|' '
		function add(list, a,n,i) {
			n = split(list, a, ",")
			for (i = 1; i <= n; i++) if (a[i] != "" && a[i] !~ /^cdn:/ && !s[a[i]]++)
				printf "%s%s", (k++ ? "," : ""), a[i]
		}
		FILENAME == P && $1 == "#pre" && $3 == "addr" { add($4) }
		FILENAME != P && ($2 == "tls" || $2 == "quic") { add($3) }
	' P=$AT_DIR/pre $AT_DIR/pdoms $AT_DIR/pre )
	[ -n "$all" ] || return 0
	stage "DNS check"
	"$EXE_DIR/diag.sh" dnsv "$all" > $AT_DIR/dns.raw 2>/dev/null
	# Keep the warning visible during the scan even after the log scrolls.
	awk -F'|' '
		$2=="spoof" || $2=="stub" || $2=="nodns" {bad=bad (bad?",":"") $1}
		$1=="#dnsplain" && $2=="tampered" {plain=$3}
		END {
			if (bad) print "Router DNS suspicious or missing: " bad
			if (plain) print "Port 53 differs from encrypted DNS (possible interception or CDN): " plain
		}' "$AT_DIR/dns.raw" > "$AT_DIR/dns.warning"
	while IFS= read -r warning; do echo "WARNING: $warning"; done < "$AT_DIR/dns.warning"
	[ "${AUTOTUNE_DNS_FIX:-1}" = 0 ] || awk -F'|' '$0 !~ /^#/ && ($2 == "spoof" || $2 == "nodns" || $2 == "stub") {
			n = split($4, a, ","); o = ""; k = 0
			for (i = 1; i <= n && k < 4; i++) {
				key = $1 " " a[i]
				if (a[i] ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ && !(key in s)) { s[key] = 1; o = o (k++ ? "," : "") a[i] }
			}
			if (o != "") print $1 "|" o }' $AT_DIR/dns.raw > $AT_DIR/resolve
	if [ -s "$AT_DIR/recovered" ]; then
		awk -F'|' '!s[$1]++' "$AT_DIR/recovered" "$AT_DIR/resolve" > "$AT_DIR/merged"
		mv "$AT_DIR/merged" "$AT_DIR/resolve"
	fi
	awk -F'|' '{ print "#dnsfix|" $1 "|" $2 }' $AT_DIR/resolve > $AT_DIR/dns
	awk -F'|' 'FILENAME == R { if ($0 ~ /^#/) print; else v[$1] = $0; next }
		{ n = split($3, a, ","); for (i = 1; i <= n; i++) if ((a[i] in v) && v[a[i]] !~ /^[^|]*\|ok\|/) print "#dns|" $1 "|" v[a[i]] }' \
		R=$AT_DIR/dns.raw $AT_DIR/dns.raw $AT_DIR/pdoms >> $AT_DIR/dns
	awk -F'|' '
		FILENAME == F { fx[$1] = $2; nf++; next }
		$0 !~ /^#/ { n++; if ($2 == "ok") ok++; next }
		$1 != "#dns" || s[$3]++ { next }
		($4 == "spoof" || $4 == "nodns" || $4 == "stub") && ($3 in fx) {
			printf "NOTE: DNS: %s - the router gives %s, the encrypted resolvers %s: the provider replaces DNS answers. Measured at %s (the encrypted resolvers): the numbers show what opens once the router resolves through DoH/DoT, the devices do not reach it until then\n", $3, ($5 == "" ? "no address" : $5), $6, fx[$3]; next }
		$4 == "spoof" || $4 == "nodns" || $4 == "stub" {
			printf "NOTE: DNS: %s - the router gives %s, the encrypted resolvers %s: the provider replaces DNS answers, no strategy can open it until the router resolves through DoH/DoT\n", $3, ($5 == "" ? "no address" : $5), $6; next }
		$4 == "fakeip" { printf "NOTE: DNS: %s - the fake address of a proxy (%s): it goes through the proxy, not zapret2\n", $3, $5; next }
		$4 == "differs" { printf "NOTE: DNS: %s - the router gives %s, the encrypted resolvers %s (another node of a CDN, or replaced)\n", $3, $5, $6; next }
		$4 == "unknown" { u = u " " $3 }
		END { if (u != "") print "NOTE: DNS could not be checked (no encrypted resolver answered from the router):" u
		      printf "DNS check: %d domains, the router answers like the encrypted resolvers for %d%s\n", n, ok, (nf ? sprintf(", %d measured at the addresses of the encrypted resolvers", nf) : "") }' \
		F=$AT_DIR/resolve $AT_DIR/resolve $AT_DIR/dns.raw $AT_DIR/dns
	rsv=$( awk -F'|' '{ printf "%s--resolve %s:443:%s", (NR > 1 ? " " : ""), $1, $2 }' $AT_DIR/resolve )
	[ -z "$rsv" ] || AUTOTUNE_CURL_OPT="${AUTOTUNE_CURL_OPT:+$AUTOTUNE_CURL_OPT }$rsv"
}

at_ips()
{
	local a
	a=$( awk -F'|' -v D="$1" '$1 == D { gsub(",", "\n", $2); print $2; exit }' $AT_DIR/resolve 2>/dev/null )
	if [ -n "$a" ]; then echo "$a"; else resolve_ips "$1"; fi
}

none_notes()
{
	local p bad nfx unk
	for p in $( echo "$profiles" | tr ',' ' ' ); do
		grep -q "^#sites|$p|" $AT_RES || continue
		awk -F'|' -v P="$p" '$1 == "#sites" && $2 == P && $3 + 0 > 0 { f = 1; exit } END { exit !f }' $AT_RES && continue
		bad=$( awk -F'|' -v P="$p" '$1 == "#dns" && $2 == P && ($4 == "spoof" || $4 == "nodns" || $4 == "stub") { printf " %s", $3 }' $AT_DIR/dns )
		nfx=$( awk -F'|' -v P="$p" '$1 == "#dnsfix" { fx[$2] = 1; next }
			$1 == "#dns" && $2 == P && ($4 == "spoof" || $4 == "nodns" || $4 == "stub") && !($3 in fx) { printf " %s", $3 }' $AT_DIR/dns )
		unk=$( awk -F'|' -v P="$p" '$1 == "#dns" && $2 == P && $4 == "unknown" { printf " %s", $3 }' $AT_DIR/dns )
		if [ -n "$nfx" ]; then
			echo "NOTE: $p: no strategy opened any blocked domain - the router DNS gives wrong addresses for$nfx: set up encrypted DNS (DoH/DoT) on the router and run again, the numbers of these domains are not real"
		elif [ -n "$bad" ]; then
			echo "NOTE: $p: no strategy opened any blocked domain, not even at the addresses of the encrypted resolvers for$bad (the router DNS gives wrong ones: fix that on the router either way) - most likely the sites are blocked by address: zapret2 cannot help there, a VPN or proxy can"
		elif [ -n "$unk" ] || [ ! -s $AT_DIR/dns ]; then
			echo "NOTE: $p: no strategy opened any blocked domain. DNS was not checked here: if the provider replaces DNS answers, no strategy can work - check DNS first (Diagnostics, DNS check)"
		else
			echo "NOTE: $p: no strategy opened any blocked domain. DNS is not the cause (the router answers like the encrypted resolvers): most likely the sites are blocked by address - zapret2 cannot help there, a VPN or proxy can"
		fi
	done
}

run_job()
{
	local profiles=$1 dtls=$2 dgoo=$3 dquic=$4 lvl=$5 rep=$6 par=$7 srcmode=${8:-blockcheck} limit=${9:-3600} started=${10} cdn=${11:--} method=${12:-seq}
	local p doms kind test first c src opt tmpcfg h3 n cmd batch names line bn open excl
	job_env || return 1
	job_pre
	job_queue
	job_dns
	job_baselines
	if [ "$method" = fast ] && ! fast_supported; then
		echo "NOTE: this nfqws2 has no --filter-mark (zapret2 1.0.5+): every candidate is measured alone"
		method=seq
	fi
	if [ "$method" = fast ]; then
		job_fast
	else
		job_seq
		job_recheck
	fi
	job_hardmix
	job_drift
	write_results
	none_notes
	stage "done"
	return 0
}

cmd_start()
{
	[ $# -ge 10 ] && [ $# -le 16 ] || die "usage: autotune.sh start <profiles> <tls_domains> <google_domains> <quic_domains> <scanlevel> <repeats> <max_minutes> <parallel> <source> [cdn_files [seq|fast [page [own_profiles [final_checks]]]]]"
	cdnl=${11:--}
	meth=${12:-seq}
	case "$meth" in seq|fast) ;; *) die "method must be seq or fast" ;; esac
	page=${13}
	[ -n "$page" ] || case "${10}" in catalog*) page=catalog ;; *) page=autotune ;; esac
	case "$page" in autotune|catalog|blockcheck) ;; *) die "page must be autotune, catalog or blockcheck" ;; esac
	if [ "$cdnl" != "-" ]; then
		for u in $( echo "$cdnl" | tr ',' ' ' ); do
			echo "$u" | grep -qE '^[A-Za-z0-9.-]+\.[A-Za-z0-9-]{2,}/[A-Za-z0-9._~%/=+@-]*$' || die "bad CDN file: $u (host/path, no scheme)"
		done
		[ $( echo "$cdnl" | tr ',' '\n' | grep -c . ) -le 8 ] || die "at most 8 CDN files"
	fi
	cust=${14}
	[ -z "$cust" ] || echo "$cust" | grep -qE '^p[0-9]+:[A-Za-z0-9.,-]+(\+p[0-9]+:[A-Za-z0-9.,-]+)*$' || die "bad list of own profiles"
	conf=${15:-$CONFIRM}
	gva=${AUTOTUNE_GVADD:-1}; [ "${16}" = nogv ] && gva=0
	conf_valid "$conf" || die "final checks must be 1..50 (a number or profile:N,...)"
	for p in $( echo "$2" | tr ',' ' ' ); do
		case "$p" in
			tls|google|quic) ;;
			vtls) ;;
			voice) voice_ok || die "the Discord voice check needs the ucode socket module: $( "$EXE_DIR/ucsock.sh" status 2>/dev/null )" ;;
			p[0-9]*)
				d=$( echo "$cust" | tr '+' '\n' | sed -n "s/^$p://p" | head -n 1 )
				[ -n "$d" ] || die "no domains for the profile $p"
				valid_domains "$d" || die "bad domain list"
				case "$( current_opt uci | opt_tool kind $p 2>/dev/null )" in tls|quic) ;; *) die "no TLS or QUIC profile number ${p#p} in NFQWS2_OPT (the Discord voice ones are profiles of their own: voice, vtls)" ;; esac
				;;
			*) die "unknown profile: $p" ;;
		esac
	done
	[ -n "$2" ] || die "select at least one profile"
	valid_domains "$3" && valid_domains "$4" && valid_domains "$5" || die "bad domain list"
	for p in $( echo "$2" | tr ',' ' ' ); do
		case $p in tls) d=$3 ;; google) d=$4 ;; quic) d=$5 ;; *) d=x ;; esac
		[ "$d" != "-" ] || die "no domains for the $p profile"
	done
	case "$6" in quick|standard|force) ;; *) die "scanlevel must be quick, standard or force" ;; esac
	in_range "$7" 1 5 || die "repeats must be 1..5"
	{ [ "$8" = 0 ] || in_range "$8" 10 480; } || die "max_minutes must be 0 (no limit) or 10..480"
	in_range "$9" 1 6 || die "parallel must be 1..6"
	case "${10}" in catalog|catalog-plugin|catalog-ext|blockcheck|both) ;; *) die "source must be catalog, catalog-plugin, catalog-ext, blockcheck or both" ;; esac
	[ "${10}" = catalog-ext ] && [ -z "$( ext_catalog )" ] &&
		die "no downloaded catalog yet: Strategy catalogs - Update now"
	[ -x "$ZAPRET_BASE/nfq2/nfqws2" ] || die "zapret2 is not installed: Service - Update installs it"
	[ -s "$ZAPRET_CONFIG" ] || "$EXE_DIR/sync_config.sh" >/dev/null 2>&1
	[ -s "$ZAPRET_CONFIG" ] || die "$ZAPRET_CONFIG missing"
	nft_queue_ok || die "$NFQUEUE_KMOD_HINT"
	running && die "autotune is already running"
	[ -f /tmp/zapret2.d/blockcheck.pid ] && kill -0 "$( cat /tmp/zapret2.d/blockcheck.pid 2>/dev/null )" 2>/dev/null &&
		die "blockcheck is running"
	"$EXE_DIR/safe-apply.sh" status 2>/dev/null | grep -q 'state: armed' &&
		die "an apply is waiting for confirmation, confirm or roll it back first"

	sweep_orphans >/dev/null
	rm -rf $AT_DIR; mkdir -p $AT_DIR
	echo $page > $AT_PAGE_F
	: > $AT_RES
	tmo=$(( $8 * 60 + 600 ))
	[ "$8" = 0 ] && tmo=172800
	[ -n "$AUTOTUNE_LIMIT_S" ] && tmo=$AUTOTUNE_LIMIT_S
	start-stop-daemon -S -b -m -p $AT_PID -c 0:$AT_GID -x /bin/sh -- -c "
		: > $AT_LOG
		{ echo '### $(date) autotune: $2 | source=${10} level=$6 repeats=$7 limit=$( [ "$8" = 0 ] && echo none || echo "$8 min" ) parallel=$9 method=$meth final=$conf'
		  AUTOTUNE_CONFIRM='$conf' AUTOTUNE_CUSTOM='$cust' AUTOTUNE_GVADD='$gva' AUTOTUNE_JOB=1 '$EXE_DIR/autotune.sh' _job '$2' '$3' '$4' '$5' '$6' '$7' '$9' '${10}' '$(( $8 * 60 ))' '$( date +%s )' '$cdnl' '$meth'
		  rc=\$?
		  [ -f $AT_WD ] && { pkill -P \"\$(cat $AT_WD)\" sleep 2>/dev/null; kill \"\$(cat $AT_WD)\" 2>/dev/null; rm -f $AT_WD; }
		  echo \"### \$(date) finished, rc=\$rc\"
		} >> $AT_LOG 2>&1
		'$EXE_DIR/autotune.sh' _keep; rm -f $AT_PID" || die "cannot start"
	start-stop-daemon -S -b -m -p $AT_WD -x /bin/sh -- -c \
		"sleep $tmo; echo '### time limit reached' >> $AT_LOG; exec '$EXE_DIR/autotune.sh' abort" ||
		echo "WARNING: no time limit watchdog"
	zap_log "autotune started: $2"
	echo "autotune started"
}

cmd__keep()
{
	keep_page
}

cmd__rank()
{
	[ "$AUTOTUNE_TEST" = 1 ] || die "internal command"
	AT_DIR=$2; AT_RES=$2/res
	write_results
	ranked "$3" any | tr '\n' ' '
	echo
}

cmd__hmstat()
{
	[ "$AUTOTUNE_TEST" = 1 ] || die "internal command"
	AT_DIR=$2
	hm_stats "$3" "$4"
}

cmd__hmnodes()
{
	[ "$AUTOTUNE_TEST" = 1 ] || die "internal command"
	AT_DIR=$2; p=$3; shift 3
	hm_nodes $p
	for d in "$@"; do is_ispcache "$d" && echo "isp $d"; done
	return 0
}

cmd__conf()
{
	[ "$AUTOTUNE_TEST" = 1 ] || die "internal command"
	shift
	for p in "$@"; do printf '%s ' "$( conf_of $p )"; done
	echo
}

cmd__job()
{
	[ "$AUTOTUNE_JOB" = 1 ] || die "internal command"
	shift
	UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/142.0.0.0 Safari/537.36'
	run_job "$@"
}

cmd_status()
{
	pg=$( at_page )
	case "$2" in autotune|catalog|blockcheck) want=$2 ;; *) want=$pg ;; esac
	if [ "$want" != "$pg" ]; then
		running && echo "state: busy" && echo "stage: another page is running ($pg)" && exit 0
		[ -f $AT_KEEP.$want.log ] || { echo "files: none"; echo "state: never run"; exit 0; }
		AT_LOG=$AT_KEEP.$want.log
		echo "files: $AT_KEEP.$want"
	else
		echo "files: /tmp/zapret2.d/autotune"
	fi
	if running; then
		echo "state: running"
	elif [ -f $AT_LOG ] && grep -q '^### aborted' $AT_LOG; then
		echo "state: aborted"
	elif [ -f $AT_LOG ] && grep -q '^### .* finished' $AT_LOG; then
		echo "state: finished"
	elif [ -f $AT_LOG ]; then
		echo "state: interrupted"
	else
		echo "state: never run"
	fi
	if [ "$want" = "$pg" ] && [ -s "$AT_DIR/dns.warning" ]; then
		sed 's/^/dns-warning: /' "$AT_DIR/dns.warning"
	fi
	[ "$want" = "$pg" ] && [ -f $AT_STAGE ] && echo "stage: $( cat $AT_STAGE )"
}

cmd_abort()
{
	was=0
	if [ -f $AT_WD ]; then
		wdp=$( cat $AT_WD 2>/dev/null )
		if [ -n "$wdp" ] && [ "$wdp" != "$$" ]; then
			pkill -P "$wdp" sleep 2>/dev/null
			kill "$wdp" 2>/dev/null
		fi
		rm -f $AT_WD
	fi
	if running; then
		was=1
		tree_kill "$( cat $AT_PID )"
		echo "### aborted $(date)" >> $AT_LOG
		echo "autotune aborted"
	else
		echo "no autotune running"
	fi
	rm -f $AT_PID
	for t in $( nft list tables 2>/dev/null | awk '$2=="inet" && $3 ~ /^blockcheck/ {print $3}' ); do
		nft delete table inet "$t" 2>/dev/null
	done
	stop_instances
	sweep_orphans
	bc_shield_down
	nft_down
	if [ $was = 1 ] && [ -s $AT_DIR/queue ]; then
		: > $AT_DIR/notes
		compute_excl "$( awk -F'|' '!s[$2]++ { print $2 }' $AT_DIR/queue | tr '\n' ',' )" >> $AT_LOG 2>&1
		nm=$( { ls $AT_DIR/probe.[0-9]* 2>/dev/null | grep -v '\.tmp$' | sed 's/.*\.//'; cut -d' ' -f1 $AT_DIR/probes.all 2>/dev/null; } | sort -u | grep -c . )
		echo "#partial|$( grep -c . $AT_DIR/queue )|$nm" >> $AT_DIR/notes
		found_by_blockcheck | awk -F'|' -v Q=$AT_DIR/queue -v DIR=$AT_DIR '
			BEGIN { while ((getline x < (DIR "/probes.all")) > 0) { split(x, y, " "); pm[y[1]] = 1 } }
			FILENAME == Q { if (($1 in pm) || (getline x < (DIR "/probe." $1)) >= 0) { close(DIR "/probe." $1)
			                  t = $6; for (i = 7; i <= NF; i++) t = t "|" $i; d[$2 "|" t] = 1 }
			                next }
			!(($2 "|" $3) in d)' $AT_DIR/queue - >> $AT_DIR/notes
		write_results
		echo "partial results: $nm measured strategies"
	elif [ $was = 1 ]; then
		found_by_blockcheck > $AT_RES.f
		n=$( grep -c . $AT_RES.f )
		[ "$n" -gt 0 ] && mv -f $AT_RES.f $AT_RES && echo "found by blockcheck2 before the abort: $n strategies (not measured)"
		rm -f $AT_RES.f
	fi
	echo "stage: aborted" > $AT_STAGE 2>/dev/null
	[ $was = 1 ] && keep_page
}

cmd_count()
{
	case "$2" in
		catalog|both)   w=all ;;
		catalog-plugin) w=plugin ;;
		catalog-ext)    w=ext ;;
		blockcheck)     w=none ;;
		*) die "source must be catalog, catalog-plugin, catalog-ext, blockcheck or both" ;;
	esac
	cf=; bf=
	case "$w" in all|plugin) [ -f "$CATALOG" ] && cf="$CATALOG" ;; esac
	case "$w" in all|ext) cf="$cf $( ext_catalog )" ;; esac
	case "$2" in blockcheck|both) bf=${AUTOTUNE_BC_LIST:-$( bc_list 2>/dev/null )} ;; esac
	key=$( { echo "$2"; ls -ln $cf $bf 2>/dev/null; } | md5sum | cut -c1-12 )
	cache=/tmp/zapret2.d/at-count.$key
	if [ ! -s $cache ]; then
		rm -f /tmp/zapret2.d/at-count.*
		{
			[ -n "$( echo $cf )" ] && awk -F'|' '
				/^[[:blank:]]*#/ || NF < 3 { next }
				$1 == "tls" || $1 == "quic" { n[$1 SUBSEP FILENAME "|" $2]++ }
				END { for (g in n) { split(g, k, SUBSEP); c = n[g]
				        q[k[1]] += 1; s[k[1]] += (c < 3 ? c : 3); a[k[1]] += c }
				      print "quick", q["tls"] + 0, q["quic"] + 0; print "standard", s["tls"] + 0, s["quic"] + 0; print "force", a["tls"] + 0, a["quic"] + 0 }' $cf
			[ -s "$bf" ] && awk -F'|' '
				$1 == "tls" || $1 == "quic" {
					s = substr($0, length($1) + 2); m = split(s, w, " "); t = ""
					for (i = 1; i <= m; i++) if (w[i] ~ /^--lua-desync=/) { x = substr(w[i], 14); sub(/:.*/, "", x); t = t "+" x }
					n[$1 SUBSEP t]++ }
				END { for (g in n) { split(g, k, SUBSEP); c = n[g]
				        q[k[1]] += 1; s[k[1]] += (c < 5 ? c : 5); a[k[1]] += c }
				      print "quick", q["tls"] + 0, q["quic"] + 0; print "standard", s["tls"] + 0, s["quic"] + 0; print "force", a["tls"] + 0, a["quic"] + 0 }' "$bf"
		} | awk '{ t[$1] += $2; q[$1] += $3 } END { for (l = 1; l <= 3; l++) { v = (l == 1) ? "quick" : ((l == 2) ? "standard" : "force"); print v "|" t[v] + 0 "|" q[v] + 0 } }' > $cache.n
		mv -f $cache.n $cache
	fi
	cat $cache
	exit 0
}

cmd_view()
{
	case "$2" in autotune|catalog|blockcheck) ;; *) die "page must be autotune, catalog or blockcheck" ;; esac
	if [ "$( at_page )" = "$2" ] && [ -f $AT_LOG ]; then pre=/tmp/zapret2.d/autotune; else pre=$AT_KEEP.$2; fi
	if [ "$1" = logtail ]; then
		n=${3:-1000}; in_range "$n" 1 100000 || die "lines must be 1..100000"
		[ -f $pre.log ] && tail -n $n $pre.log
		exit 0
	fi
	n=${3:-100}; in_range "$n" 1 100000 || die "rows must be 1..100000"
	[ -f $pre.res ] || exit 0
	awk -F'|' -v N=$n '
		function rest(k,   t, i) { t = $k; for (i = k + 1; i <= NF; i++) t = t "|" $i; return t }
		PASS != 2 {
			if ($0 ~ /^#/ || NF < 6) next
			p = $1; st = rest(6)
			if ($5 == "baseline" || $5 == "current") keep[p SUBSEP st] = 1
			else if ($2 + 0 > 0) { if (++g[p] <= N + 0) keep[p SUBSEP st] = 1 }
			else if (++b[p] <= 30) keep[p SUBSEP st] = 1
			next
		}
		$0 !~ /^#/ { if (NF >= 6 && ((p = $1) SUBSEP rest(6)) in keep) print; next }
		$1 == "#sites" || $1 == "#1620" || $1 == "#browser" || $1 == "#hardn" { if (($2 SUBSEP rest(5)) in keep) print; next }
		$1 == "#player" { if (($2 SUBSEP rest(7)) in keep) print; next }
		$1 == "#doms" { if (($2 SUBSEP rest(4)) in keep) print; next }
		$1 == "#confirmed" { if (($2 SUBSEP rest(3)) in keep) print; next }
		{ print }
		END { for (p in g) seen[p] = 1; for (p in b) seen[p] = 1
		      for (p in seen) print "#more|" p "|" g[p] + 0 "|" b[p] + 0 }' $pre.res PASS=2 $pre.res
	exit 0
}

cmd_profiles()
{
	current_opt uci | opt_tool list - 2>/dev/null | awk -F'|' '$3 == "-" { print $1 "|" $2 "|" $4 }'
	[ "$2" = voice ] && echo "voice|$( "$EXE_DIR/ucsock.sh" status 2>/dev/null )"
	exit 0
}

cmd_voice()
{
	[ "$2" = install ] || die "usage: autotune.sh voice install"
	UCSOCK_TRIES=5 "$EXE_DIR/ucsock.sh" install
}

cmd_actions()
{
	local src=uci
	[ "$2" = config ] && src=config
	for p in tls google quic voice vtls $( current_opt uci | opt_tool list - 2>/dev/null | awk -F'|' '$3 == "-" { print $1 }' ); do
		a=$( current_opt "$src" | opt_tool actions $p 2>/dev/null ) && echo "$p|$a"
	done
	exit 0
}

cmd_render()
{
	case "$2" in tls|google|quic|voice|vtls) ;; p[0-9]*) echo "$2" | grep -qE '^p[0-9]+$' || die "bad profile" ;; *) die "profile must be tls, google, quic, voice, vtls or pN" ;; esac
	st=$( printf '%s\n' "$3" | strat_fix )
	valid_strategy "$st" || die "bad strategy"
	src=${4:-uci}
	case "$src" in uci|config) ;; *) die "source must be uci or config" ;; esac
	out=$( current_opt $src | opt_tool render "$2" "$st" )
	rc=$?
	[ $rc = 3 ] && die "no $2 profile in NFQWS2_OPT"
	[ $rc = 0 ] || exit $rc
	echo "$out" | decl_fix | opt_format
	exit 0
}

GD=/tmp/zapret2.d/guard
GD_DELAYS=${AUTOTUNE_GUARD_DELAYS:-120 900 3600}

guard_doms()
{
	[ -f $AT_DIR/pdoms ] || return 0
	awk -F'|' -v P="$1" '$1 == P { print $3; exit }' $AT_DIR/pdoms | tr ',' '\n' |
		awk -v E=" $( awk -F'|' -v P="$1" '$1 == P { print $2 }' $AT_DIR/excl 2>/dev/null ) " -v S=$AT_DIR/stuck -v P="$1" '
			BEGIN { while ((getline l < S) > 0) { split(l, f, "|"); if (f[1] == P) st[f[2]] = 1 } }
			$0 != "" && $0 !~ /^cdn:/ && index(E, " " $0 " ") == 0 && !($0 in st)' | head -n 8 | tr '\n' ' '
}

guard_measure()
{
	local d i t opt=--tlsv1.3
	curl_has_tls13 || opt=
	rm -f $GD.m.*
	for d in "$@"; do
		(
			for i in 1 2; do
				case "$d" in
					*:*) probe_vtls "$d" "" 4 | cut -d' ' -f1 ;;
					*[!0-9.]*)
						t=$( curl -4 -s -I -o /dev/null $opt $AUTOTUNE_CURL_OPT --max-time 4 -w '%{time_appconnect}' "https://$d/" 2>/dev/null )
						if [ -n "$( echo "$t" | tr -d '0.' )" ]; then echo ok; else echo fail; fi ;;
					*) probe_voice "$d" | cut -d' ' -f1 ;;
				esac
			done > "$GD.m.$( echo "$d" | md5sum | cut -c1-12 )"
		) &
	done
	wait
	cat $GD.m.* 2>/dev/null | awk '{ n++; if ($1 == "ok") o++ } END { print o + 0, n + 0 }'
	rm -f $GD.m.*
}

cmd__guard()
{
	[ "$AUTOTUNE_GUARDJOB" = 1 ] || die "internal command"
	IFS='|' read -r gp ga gok gn gdoms < $GD.state || exit 0
	for dl in $GD_DELAYS; do
		while [ $( date +%s ) -lt $(( ga + dl )) ]; do
			sleep 1
			[ "$( cut -d'|' -f2 $GD.state 2>/dev/null )" = "$ga" ] || exit 0
		done
		echo "$( date +%s ) $( guard_measure $gdoms )" >> $GD.checks
	done
	exit 0
}

cmd_guard()
{
	if [ "$2" = dismiss ]; then
		rm -f $GD.state $GD.checks
		exit 0
	fi
	[ -s $GD.state ] || exit 0
	IFS='|' read -r gp ga gok gn gdoms < $GD.state
	set -- $GD_DELAYS
	awk -v P="$gp" -v A="$ga" -v B="$gok" -v N="$gn" -v OF=$# '
		{ k++; o = $2; n = $3 }
		END {
			v = "watching"
			if (k) {
				if (N > 0 && n > 0 && B / N - o / n >= 0.25 && B * n / N - o >= 2) v = "worse"
				else if (k >= OF) v = "ok"
			}
			printf "#guard|%s|%s|%d|%d|%d|%d|%d|%d|%s\n", P, A, B, N, o, n, k, OF, v
		}' $GD.checks 2>/dev/null
	exit 0
}

cmd_apply()
{
	"$0" render "$2" "$3" uci > /tmp/zapret2.d/opt.new || { cat /tmp/zapret2.d/opt.new; rm -f /tmp/zapret2.d/opt.new; exit 2; }
	gdoms=; gbefore=
	[ "${AUTOTUNE_GUARD:-1}" = 0 ] || gdoms=$( guard_doms "$2" )
	[ -n "$gdoms" ] && gbefore=$( guard_measure $gdoms )
	"$EXE_DIR/safe-apply.sh" opt /tmp/zapret2.d/opt.new
	rc=$?
	rm -f /tmp/zapret2.d/opt.new
	if [ $rc = 0 ] && [ -n "$gbefore" ] && [ "${gbefore%% *}" -gt 0 ]; then
		echo "$2|$( date +%s )|${gbefore% *}|${gbefore#* }|$gdoms" > $GD.state
		: > $GD.checks
		AUTOTUNE_GUARDJOB=1 start-stop-daemon -S -b -x "$0" -- _guard 2>/dev/null
		echo "guard: ${gbefore% *} of ${gbefore#* } connections to the blocked domains opened before the change; checked again in 2, 15 and 60 minutes"
	else
		[ $rc = 0 ] && rm -f $GD.state $GD.checks
	fi
	exit $rc
}

LAB_LOG=${AUTOTUNE_LAB_LOG:-/tmp/zapret2.d/diag.log}
LAB_PID=/tmp/zapret2.d/lab.pid
LAB_RES=/tmp/zapret2.d/lab.res
LAB_LIST=${AUTOTUNE_LAB_LIST:-/usr/share/zapret2-luci/lab-strategies.txt}
LAB_GAP=${AUTOTUNE_LAB_GAP:-65}
LAB_PACE=${AUTOTUNE_LAB_PACE:-3}
LAB_TMO=${AUTOTUNE_LAB_TMO:-6}
LAB_SYNW=${AUTOTUNE_LAB_SYNW:-1}

lab_running() { [ -s $LAB_PID ] && kill -0 "$( cat $LAB_PID 2>/dev/null )" 2>/dev/null; }

lab_targets()
{
	if [ -n "$AUTOTUNE_LAB_TARGETS" ]; then echo "$AUTOTUNE_LAB_TARGETS" | tr ',' '\n' | tr '=' ' '; return 0; fi
	awk 'NF >= 2 && !s[$2]++ { print $1, $2 }' $YT_NODES 2>/dev/null | head -n 4
}

lab_one()
{
	local out code tc ta
	if [ -n "$AUTOTUNE_LAB_PROBE" ]; then $AUTOTUNE_LAB_PROBE "$1" "$2" "$3" "$4"; return; fi
	out=$( "$CURLT" -4 -s -o /dev/null $TLSOPT $AUTOTUNE_CURL_OPT --local-port "$3" ${4:+--connect-timeout $4} --max-time $LAB_TMO --resolve "$1:443:$2" \
		-w '%{http_code} %{time_connect} %{time_appconnect}' "https://$1/generate_204" 2>/dev/null )
	read -r code tc ta <<-EOF
	$out
	EOF
	case "$code" in
		2*|3*|4*) echo "ok $( to_ms "$ta" )" ;;
		*) case "$tc" in ''|0|0.0*|0,0*) echo "nosyn" ;; *) echo "cut" ;; esac ;;
	esac
}

LAB_SYS=/tmp/zapret2.d/lab.sys

lab_sys_restore()
{
	local kv
	[ -s $LAB_SYS ] || return 0
	while read -r kv; do [ -n "$kv" ] && sysctl -qw "$kv" 2>/dev/null; done < $LAB_SYS
	rm -f $LAB_SYS
}

lab_sys_set()
{
	local kv k
	for kv in $( echo "$1" | tr "," " " ); do
		k=${kv%%=*}
		case "$k" in net.ipv4.tcp_window_scaling|net.ipv4.tcp_timestamps|net.ipv4.tcp_sack|net.ipv4.tcp_ecn) ;; *) continue ;; esac
		case "${kv#*=}" in 0|1|2) ;; *) continue ;; esac
		echo "$k=$( sysctl -n "$k" 2>/dev/null )" >> $LAB_SYS
		sysctl -qw "$kv" 2>/dev/null
	done
}

lab_up()
{
	local label=$1 c=$2 bare=$3 cmd
	if ! build_cmd 0 "$LABP" "$c" "$bare" > $AT_DIR/lab.build 2>&1; then
		echo "  [$label] not accepted by nfqws2: $( tail -n 1 $AT_DIR/lab.build )"
		echo "#lab|$label|skip|0|0|0|$c" >> $LAB_RES
		return 1
	fi
	nft_up 0 || { echo "ERROR: cannot create the nft table"; return 2; }
	set -f
	cmd=$( sed "s/--qnum=[0-9]*/--qnum=$AT_QBASE/; s/--fwmark=[0-9a-fA-Fx]*/--fwmark=$TM/" $AT_DIR/cmd.0 )
	start-stop-daemon -S -b -m -p $AT_DIR/nfq.0.pid -x "$ZAPRET_BASE/nfq2/nfqws2" -- $cmd
	set +f
	wait_queue $AT_QBASE $AT_DIR/nfq.0.pid || echo "  WARNING: the test nfqws2 did not start"
	return 0
}

lab_redial()
{
	local c=$1 pairs=$2 pr port name ip r k p2 hit n=0 a1=0 a2=0 a3=0 none=0 line=
	lab_up "another port" "$c" || return $?
	for pr in $pairs; do
		port=${pr%%:*}; ip=${pr#*:}; ip=${ip%%:*}; name=${pr##*:}
		n=$((n + 1)); hit=0; k=1
		while [ $k -le 3 ]; do
			p2=$(( port + 11 * k ))
			r=$( lab_one "$name" "$ip" "$p2" $LAB_SYNW )
			sleep $LAB_PACE
			case "$r" in ok*) hit=$k; break ;; esac
			k=$((k + 1))
		done
		case $hit in
			1) a1=$((a1 + 1)); line="$line $port:1st(${r#ok }ms)" ;;
			2) a2=$((a2 + 1)); line="$line $port:2nd(${r#ok }ms)" ;;
			3) a3=$((a3 + 1)); line="$line $port:3rd(${r#ok }ms)" ;;
			*) none=$((none + 1)); line="$line $port:none" ;;
		esac
	done
	stop_instances
	nft_down
	echo "  [another port] $n pairs that failed, each again from up to 3 other source ports (SYN wait $LAB_SYNW s): answered from the 1st $a1, the 2nd $a2, the 3rd $a3, from none $none |$line"
	echo "#labredial|$n|$a1|$a2|$a3|$none" >> $LAB_RES
	return 0
}

lab_round()
{
	local label=$1 c=$2 pairs=$3 bare=$4 tw=$5 pr port name ip r ok=0 n=0 ms=0 nosyn=0 line=
	lab_up "$label" "$c" "$bare" || return $?
	case "$tw" in
		"@sys "*) lab_sys_set "${tw#@sys }" ;;
		"@mss "*) nft "add rule inet $NFT_T bloc tcp sport $( slot_ports 0 ) tcp flags syn tcp option maxseg size set ${tw#@mss }" 2>/dev/null || echo "  WARNING: the MSS rule was not accepted" ;;
	esac
	for pr in $pairs; do
		port=${pr%%:*}; ip=${pr#*:}; ip=${ip%%:*}; name=${pr##*:}
		r=$( lab_one "$name" "$ip" "$port" )
		n=$((n + 1))
		case "$r" in
			ok*) ok=$((ok + 1)); ms=$(( ms + ${r#ok } )); line="$line $port:ok" ;;
			nosyn) nosyn=$((nosyn + 1)); line="$line $port:nosyn" ;;
			*) line="$line $port:cut" ;;
		esac
		echo "$pr $r" >> $AT_DIR/lab.last
		sleep $LAB_PACE
	done
	lab_sys_restore
	stop_instances
	nft_down
	[ $ok -gt 0 ] && ms=$(( ms / ok ))
	LAB_OK=$ok; LAB_N=$n; LAB_NOSYN=$nosyn
	echo "  [$label] answered $ok of $n$( [ $ok -gt 0 ] && echo ", TLS in $ms ms on average" )$( [ $nosyn -gt 0 ] && echo ", $nosyn with no answer to the SYN" ) |$line"
	echo "#lab|$label|$ok|$n|$ms|$nosyn|$c" >> $LAB_RES
	if [ $nosyn -ge 2 ]; then
		echo "  NOTE: the servers stopped answering SYNs (the provider's penalty on the range after a streak of failures): waiting 45 s"
		sleep 45
	fi
	return 0
}

lab_run()
{
	local cur seg c t i j k pairs= bad= allbad= good= sel= nt label r1 first
	limit=900
	AT_DIR=/tmp/zapret2.d/lab; AT_ORIG=$AT_DIR/config.orig; AT_RES=$AT_DIR/res.unused; AT_STAGE=/tmp/zapret2.d/lab.stage
	rm -rf $AT_DIR; : > $LAB_RES
	job_env || return 1
	LABP=google
	cur=$( current_opt config $AT_ORIG | opt_tool actions google 2>/dev/null )
	[ -n "$cur" ] || { LABP=tls; cur=$( current_opt config $AT_ORIG | opt_tool actions tls 2>/dev/null ); }
	[ -n "$cur" ] || { echo "ERROR: no TLS profile in NFQWS2_OPT"; return 1; }
	lab_targets > $AT_DIR/lab.targets
	nt=$( grep -c . $AT_DIR/lab.targets )
	if [ "$nt" = 0 ]; then echo "ERROR: no video server filtered by address is known yet - run the YouTube check (Diagnostics) first"; return 1; fi
	echo "Servers ($nt): $( awk '{ printf "%s%s", (NR > 1 ? ", " : ""), $2 }' $AT_DIR/lab.targets )"
	echo "Profile $LABP, the strategy in use: $cur"
	echo "On these servers the answer depends on the pair (source port, server), so: first the strategy in use on 10 pairs, then every pair that failed again from up to 3 other source ports, then the listed methods (if any) and the strategy in use once more on the pairs that failed."
	i=0
	while [ $i -lt 10 ]; do
		k=$(( i % nt + 1 ))
		t=$( sed -n "${k}p" $AT_DIR/lab.targets )
		pairs="$pairs $(( AT_PBASE + i )):${t#* }:${t%% *}"
		i=$((i + 1))
	done
	: > $AT_DIR/lab.last
	stage "lab: the strategy in use"
	lab_round "in use" "$cur" "$pairs" || return 1
	bad=$( awk '$2 != "ok" { print $1 }' $AT_DIR/lab.last | head -n 4 | tr '\n' ' ' )
	allbad=$( awk '$2 != "ok" { print $1 }' $AT_DIR/lab.last | tr '\n' ' ' )
	good=$( awk '$2 == "ok" { print $1 }' $AT_DIR/lab.last | head -n 1 )
	if [ -z "$bad" ]; then
		echo "Every pair answered with the strategy in use: nothing to improve on these ports right now (the filter was not seen)."
		echo "#labend|nobad" >> $LAB_RES
		return 0
	fi
	sel="$bad$good"
	echo "Pairs that failed: $( echo $bad | wc -w ); the methods are tried on them$( [ -n "$good" ] && echo " and on one that worked" )."
	sleep $LAB_PACE
	stage "lab: another source port"
	lab_redial "$cur" "$allbad"
	[ $? = 2 ] && return 1
	first=${cur%%--lua-desync=*}; seg=${cur#"$first"}
	j=0
	while read -r label c <&3; do
		case "$label" in ''|'#'*) continue ;; esac
		j=$((j + 1))
		sleep $LAB_GAP
		: > $AT_DIR/lab.last
		stage "lab: $label"
		case "$c" in
			"@"*) lab_round "$label" "$cur" "$sel" "" "$c" ;;
			*) lab_round "$label" "$first$c $seg" "$sel" ;;
		esac
		[ $? = 2 ] && return 1
		r1=$( awk -v B=" $bad" '{ if (index(B, " " $1 " ") && $2 == "ok") n++ } END { print n + 0 }' $AT_DIR/lab.last )
		echo "      of the pairs that failed before: $r1 of $( echo $bad | wc -w ) answered"
		echo "#labbad|$label|$r1|$( echo $bad | wc -w )" >> $LAB_RES
	done 3< $LAB_LIST
	[ $j = 0 ] && LAB_GAP=$LAB_PACE
	sleep $LAB_GAP
	: > $AT_DIR/lab.last
	stage "lab: the strategy in use, again"
	lab_round "in use, again" "$cur" "$sel"
	r1=$( awk -v B=" $bad" '{ if (index(B, " " $1 " ") && $2 == "ok") n++ } END { print n + 0 }' $AT_DIR/lab.last )
	echo "      of the pairs that failed before: $r1 of $( echo $bad | wc -w ) answered (0 = the pairs kept their class, the comparison holds)"
	echo "#labbad|in use, again|$r1|$( echo $bad | wc -w )" >> $LAB_RES
	echo "#labend|done" >> $LAB_RES
	echo
	echo "Result (pairs that failed with the strategy in use -> answered with the method):"
	awk -F'|' '$1 == "#labbad" { printf "  %-28s %d of %d\n", $2, $3, $4 }' $LAB_RES
	return 0
}

cmd_lab()
{
	case "$2" in
		start)
			lab_running && die "the test already runs"
			running && die "a strategy selection runs"
			[ -f /tmp/zapret2.d/blockcheck.pid ] && kill -0 "$( cat /tmp/zapret2.d/blockcheck.pid 2>/dev/null )" 2>/dev/null && die "blockcheck is running"
			start-stop-daemon -S -b -m -p $LAB_PID -c 0:$AT_GID -x /bin/sh -- -c "
				{ echo '### $(date) test of methods on the video servers filtered by address'
				  AUTOTUNE_JOB=1 '$EXE_DIR/autotune.sh' lab run
				  echo \"### \$(date) finished, rc=\$?\"
				} > $LAB_LOG 2>&1
				rm -f $LAB_PID" || die "cannot start"
			zap_log "test of methods on the address-filtered video servers started"
			echo "started"
			;;
		run)
			lab_sys_restore
			lab_run
			rc=$?
			lab_sys_restore; stop_instances 2>/dev/null; nft_down
			exit $rc
			;;
		abort)
			if lab_running; then
				tree_kill "$( cat $LAB_PID )" 2>/dev/null || kill "$( cat $LAB_PID )" 2>/dev/null
				AT_DIR=/tmp/zapret2.d/lab; lab_sys_restore; stop_instances; nft_down
				rm -f $LAB_PID
				echo "### aborted" >> $LAB_LOG
			fi
			echo "stopped"
			;;
		status)
			if lab_running; then echo "state|running"; else echo "state|idle"; fi
			[ -s $LAB_RES ] && grep '^#lab' $LAB_RES
			grep -q '^### .*test of methods on the video servers' $LAB_LOG 2>/dev/null && tail -n ${3:-40} $LAB_LOG | sed 's/^/log|/'
			;;
		*) die "usage: autotune.sh lab start|status [lines]|abort" ;;
	esac
	exit 0
}

case "$1" in
	start) cmd_start "$@" ;;
	lab) cmd_lab "$@" ;;
	_keep) cmd__keep "$@" ;;
	_job) cmd__job "$@" ;;
	_rank) cmd__rank "$@" ;;
	_conf) cmd__conf "$@" ;;
	_hmstat) cmd__hmstat "$@" ;;
	_hmnodes) cmd__hmnodes "$@" ;;
	status) cmd_status "$@" ;;
	abort) cmd_abort "$@" ;;
	count) cmd_count "$@" ;;
	view|logtail) cmd_view "$@" ;;
	profiles) cmd_profiles "$@" ;;
	voice) cmd_voice "$@" ;;
	actions) cmd_actions "$@" ;;
	check-order) current_opt uci | opt_tool check-order - ;;
	render) cmd_render "$@" ;;
	apply) cmd_apply "$@" ;;
	guard) cmd_guard "$@" ;;
	_guard) cmd__guard "$@" ;;
	*)
		die "usage: autotune.sh start ... | status [page] | abort | count <source> | view|logtail <page> [n] | profiles [voice] | voice install | actions | render <profile> <strategy> [uci|config] | apply <profile> <strategy> | guard [dismiss]"
		;;
esac
exit 0
