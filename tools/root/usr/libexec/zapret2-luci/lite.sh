#!/bin/sh

EXE_DIR=$(cd "$(dirname "$0")" 2>/dev/null || exit 1; pwd)
[ -f "$EXE_DIR/comfunc.sh" ] || { echo "ERROR: file $EXE_DIR/comfunc.sh not found!"; exit 1; }
. $EXE_DIR/comfunc.sh

LITE_DIR=${LITE_DIR:-/etc/zapret2-luci}
LITE_RES=$LITE_DIR/lite.res
LITE_POS=$LITE_DIR/lite.pos
LITE_SITES=$LITE_DIR/lite.sites
LITE_HEALTH=$LITE_DIR/lite.health
LITE_VERIFY=$LITE_DIR/lite.verify
LITE_ST=${LITE_ST:-/tmp/zapret2.d/lite.state}
LITE_LOG=${LITE_LOG:-/tmp/zapret2.d/lite.log}
LITE_PID=/tmp/zapret2.d/lite.pid
LITE_ALL="tls google quic voice vtls"
LITE_TLS="rutracker.org,rutor.info,x.com,discord.com,linkedin.com,instagram.com,pornhub.com,flibusta.is"
LITE_GOOGLE="youtube.com,i.ytimg.com,yt3.ggpht.com"
LITE_QUIC="youtube.com,discord.com,cloudflare.com"
LITE_CDN="cdnjs.cloudflare.com/ajax/libs/three.js/r128/three.min.js,cdn.jsdelivr.net/npm/vue@3.4.21/dist/vue.global.prod.js,cdn.akamai.steamstatic.com/steam/apps/570/ss_ad8eee787704745ccdecdfde3a5cd2733704898d.1920x1080.jpg,upload.wikimedia.org/wikipedia/commons/thumb/3/3f/Fronalpstock_big.jpg/1280px-Fronalpstock_big.jpg,yastatic.net/jquery/3.3.1/jquery.min.js,ei.phncdn.com/www-static/images/vmobile/eighteen-plus-ru.png"
LITE_CHECKS="tls:5,google:5,quic:5,voice:3,vtls:3"
TG=${LITE_TG:-$EXE_DIR/tg.sh}
AT="$EXE_DIR/autotune.sh"
DIAG=${LITE_DIAG:-$EXE_DIR/diag.sh}
CATALOG=${LITE_CATALOG:-$EXE_DIR/catalog.sh}
PREFS=/etc/zapret2-luci/ui-prefs.json
LITE_ON=$LITE_DIR/lite.on
LITE_OFF=$LITE_DIR/lite.off
LITE_BUSY=/tmp/zapret2.d/lite.busy

say() { echo "### $( date '+%H:%M:%S' ) $*" >> "$LITE_LOG"; }

stage() { echo "$1|$( date +%s )|$2" > "$LITE_ST"; say "$2"; }

running() { [ -f $LITE_PID ] && kill -0 "$( cat $LITE_PID 2>/dev/null )" 2>/dev/null; }

nfq_run() { ${LITE_NFQ_CHECK:-pidof nfqws2} >/dev/null 2>&1; }

voice_can() { [ -n "$LITE_VOICE" ] && { [ "$LITE_VOICE" = 1 ]; return; }; [ "$( "$AT" profiles voice 2>/dev/null | sed -n 's/^voice|//p' | head -n 1 )" = ok ]; }

profiles() { if voice_can; then echo "tls google quic voice vtls"; else echo "tls google quic vtls"; fi; }

valid_dom() { echo "$1" | grep -qE '^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$'; }

doms()
{
	local d=
	[ -s $PREFS ] && d=$( jsonfilter -i $PREFS -e "@.selection.domains_$1" 2>/dev/null | tr ' \n\r\t;' ',,,,,' | tr -s ',' | sed 's/^,//; s/,$//' )
	if [ -n "$d" ] && echo "$d" | grep -qE '^[A-Za-z0-9.,-]+$'; then echo "$d"; else echo "$2"; fi
}

tls_doms()
{
	{ doms tls "$LITE_TLS" | tr ',' '\n'; cat "$LITE_SITES" 2>/dev/null; } | awk 'NF && !s[$0]++' | head -n 24 | tr '\n' ',' | sed 's/,$//'
}

rows() { awk -F'|' -v P="$1" '$1 == P && $2 + 0 > 0 && $5 != "baseline" { print substr($0, length($1) + length($2) + length($3) + length($4) + length($5) + 6) }' "$LITE_RES" 2>/dev/null | awk 'NF && !s[$0]++'; }

row_n() { rows "$1" | grep -c .; }

pos() { local n; n=$( sed -n "s/^$1|//p" "$LITE_POS" 2>/dev/null | head -n 1 ); echo "${n:-0}"; }

pos_set() { { grep -v "^$1|" "$LITE_POS" 2>/dev/null; echo "$1|$2"; } > "$LITE_POS.new"; mv -f "$LITE_POS.new" "$LITE_POS"; }

cur() { "$AT" actions 2>/dev/null | sed -n "s/^$1|//p" | head -n 1 | tr -s ' '; }

fp()
{
	local a p
	a=$( "$AT" actions 2>/dev/null )
	for p in $LITE_ALL; do echo "$p|$( printf '%s' "$a" | sed -n "s/^$p|//p" | head -n 1 | tr -s ' ' )"; done
	[ -x "$DIAG" ] && echo "youtube|$( "$DIAG" litefp 2>/dev/null | head -n 1 )"
	return 0
}

busy() { local t; t=$( cat $LITE_BUSY 2>/dev/null ); [ -n "$t" ] && [ $(( $( date +%s ) - t )) -lt 600 ] 2>/dev/null; }

lite_on() { mkdir -p "$LITE_DIR"; fp > "$LITE_ON"; rm -f "$LITE_OFF" $LITE_BUSY; }

lite_check()
{
	local what= p n s
	running && return 0
	busy && return 0
	if [ ! -s "$LITE_ON" ]; then
		[ -s "$LITE_OFF" ] || [ ! -s "$LITE_POS" ] || [ ! -s "$LITE_RES" ] || {
			for p in $LITE_ALL; do
				n=$( pos $p ); [ "$n" -ge 1 ] || continue
				s=$( rows $p | sed -n "${n}p" | tr -s ' ' )
				[ -z "$s" ] || [ "$s" = "$( cur $p )" ] || what="$what${what:+,}$p"
			done
			if [ -z "$what" ]; then lite_on; else echo "$( date +%s )|$what" > "$LITE_OFF"; fi
		}
		return 0
	fi
	fp > /tmp/zapret2.d/lite.fp
	if ! cmp -s /tmp/zapret2.d/lite.fp "$LITE_ON"; then
		what=$( awk -F'|' 'NR == FNR { a[$1] = $0; next } a[$1] != $0 { printf "%s%s", (n++ ? "," : ""), $1 }' "$LITE_ON" /tmp/zapret2.d/lite.fp )
		echo "$( date +%s )|${what:-settings}" > "$LITE_OFF"
		rm -f "$LITE_ON"
		zap_log "Lite mode: switched off - changed outside it: ${what:-settings}"
	fi
	rm -f /tmp/zapret2.d/lite.fp
	return 0
}

keep_cur()
{
	local c i
	c=$( cur $1 )
	[ -n "$c" ] || return 1
	if [ "$1" = google ] && grep -q '^#vbest|google|' "$LITE_RES" &&
		[ "$(rows google | head -n1)" = "$(sed -n 's/^#vbest|google|//p' "$LITE_RES" | head -n1)" ]; then
		return 1
	fi
	i=$( awk -F'|' -v P="$1" -v C="$c" '
		function st(   s) { s = substr($0, length($1) + length($2) + length($3) + length($4) + length($5) + 6); gsub(/ +/, " ", s); return s }
		$1 == "#sites" && $2 == P { s = substr($0, length($1) + length($2) + length($3) + length($4) + 5); gsub(/ +/, " ", s); sn[s] = $3 + 0; next }
		$1 == "#hardmix" && $2 == P { s = substr($0, length($1) + length($2) + length($3) + length($4) + length($5) + length($6) + length($7) + length($8) + length($9) + length($10) + length($11) + 12); gsub(/ +/, " ", s); hm[s] = 1; hw[s] = ($8 > $9 && $10 + 0 < 0.05); next }
		$1 == P && $2 + 0 > 0 && $5 != "baseline" { s = st(); if (s in seen) next; seen[s] = 1; n++; S[n] = s; ok[n] = $2 + 0; t[n] = $3 + 0; av[n] = $4 + 0; if (s == C) ci = n }
		function sites(k) { return (S[k] in sn) ? sn[S[k]] : (ok[k] == t[k]) }
		END {
			if (!ci || ci == 1) { print 0; exit }
			if ((S[1] in hm) && (S[ci] in hm)) { print (hw[S[1]] ? 0 : ci); exit }
			b = sites(1); c = sites(ci)
			if (b > c || (b == c && av[1] < av[ci] * 0.8) || hw[S[1]]) { print 0; exit }
			print ci
		}' "$LITE_RES" 2>/dev/null )
	[ "${i:-0}" -gt 1 ] 2>/dev/null || return 1
	awk -F'|' -v P="$1" -v C="$c" '
		{ L[NR] = $0; s = substr($0, length($1) + length($2) + length($3) + length($4) + length($5) + 6); gsub(/ +/, " ", s)
		  m[NR] = ($1 == P && $2 + 0 > 0 && $5 != "baseline" && s == C); if ($1 == P && !f) f = NR }
		END { for (k = 1; k <= NR; k++) { if (k == f) for (j = 1; j <= NR; j++) if (m[j]) print L[j]
		                                  if (!m[k]) print L[k] } }' "$LITE_RES" > "$LITE_RES.new" && mv -f "$LITE_RES.new" "$LITE_RES"
	return 0
}

put_opt()
{
	local new
	new=$( cat "$1" )
	[ -n "$new" ] || return 1
	uci set "$ZAPRET_CFG_SEC.NFQWS2_OPT=
$new
" && uci commit $ZAPRET_CFG_NAME || return 1
	return 0
}

# Reconcile the selector with the actual configuration after rollback or refusal.
sync_positions()
{
	local p current
	[ -s "$LITE_RES" ] || return 0
	: > "$LITE_POS.new" || return 1
	for p in $LITE_ALL; do
		current=$(cur "$p")
		rows "$p" | awk -v p="$p" -v c="$current" '
			{ gsub(/ +/, " "); if ($0 == c && !n) n=NR }
			END { print p "|" (n+0) }' >> "$LITE_POS.new"
	done
	mv -f "$LITE_POS.new" "$LITE_POS"
}

apply_set()
{
	local p s n c old changed= list=
	old=$( uci -q get $ZAPRET_CFG_SEC.NFQWS2_OPT )
	for p in $LITE_ALL; do
		n=$( pos $p )
		[ "$n" -ge 1 ] || continue
		s=$( rows $p | sed -n "${n}p" )
		[ -n "$s" ] || continue
		c=$( cur $p )
		[ "$( echo "$s" | tr -s ' ' )" = "$c" ] && continue
		if "$AT" render $p "$s" uci > /tmp/zapret2.d/lite.opt 2>/dev/null && put_opt /tmp/zapret2.d/lite.opt; then
			changed=1; list="$list $p"
		else
			say "the $p profile: the strategy could not be put into the config"
			rm -f /tmp/zapret2.d/lite.opt
			uci set "$ZAPRET_CFG_SEC.NFQWS2_OPT=$old"; uci commit $ZAPRET_CFG_NAME
			return 1
		fi
	done
	rm -f /tmp/zapret2.d/lite.opt
	[ -n "$changed" ] || { say "nothing to change: the strategies in use are the chosen ones"; return 0; }
	if "$EXE_DIR/safe-apply.sh" apply 0 reload >> "$LITE_LOG" 2>&1; then
		say "applied:$list"
		return 0
	fi
	uci set "$ZAPRET_CFG_SEC.NFQWS2_OPT=$old"; uci commit $ZAPRET_CFG_NAME
	say "the new strategies were refused, the config is as it was"
	return 1
}

try_site()
{
	local result
	if [ -n "$LITE_PROBE" ]; then "$LITE_PROBE" "$1"; return; fi
	result=$(DIAG_TMO=5 "$DIAG" verify-site "$1" 2>/dev/null)
	case "$result" in
		OK) return 0 ;;
		*) echo "$result"; return 1 ;;
	esac
}

verify()
{
	local d list ok=0 n=0 bad= result
	[ -n "$LITE_NOWAIT" ] || sleep 8
	list=$( { tls_doms; echo; doms google "$LITE_GOOGLE"; } | tr ',' '\n' | awk 'NF && !s[$0]++' )
	rm -f /tmp/zapret2.d/lite.v.*
	for d in $list; do
		( if result=$(try_site "$d"); then echo "$d ok"; else echo "$d fail $result"; fi ) > "/tmp/zapret2.d/lite.v.$( echo "$d" | md5sum | cut -c1-12 )" &
	done
	wait
	ok=$( cat /tmp/zapret2.d/lite.v.* 2>/dev/null | grep -c ' ok$' )
	n=$( cat /tmp/zapret2.d/lite.v.* 2>/dev/null | grep -c . )
	awk '$2=="fail" && $3~/^[A-Z]+$/ {print "site " $1 " " $3}' /tmp/zapret2.d/lite.v.* >> "$LITE_LOG" 2>/dev/null
	bad=$( cat /tmp/zapret2.d/lite.v.* 2>/dev/null | awk '$2 == "fail" { printf "%s%s", s, $1; s = "," }' )
	rm -f /tmp/zapret2.d/lite.v.*
	echo "$( date +%s )|$ok|$n|$bad" > "$LITE_VERIFY"
	say "after it: $ok of $n sites open${bad:+, not opening: $bad}"
}

verify_bg() { if [ -n "$LITE_FG" ]; then verify; else ( verify ) </dev/null >/dev/null 2>&1 & fi; }

service_up()
{
	[ -x "$ZAPRET_INITD" ] || return 0
	"$ZAPRET_INITD" enabled >/dev/null 2>&1 || { "$ZAPRET_INITD" enable >/dev/null 2>&1; say "zapret2: autostart switched on"; }
	[ "$( uci -q get $ZAPRET_CFG_SEC.NFQWS2_ENABLE )" = 0 ] && { uci set $ZAPRET_CFG_SEC.NFQWS2_ENABLE=1; uci commit $ZAPRET_CFG_NAME; say "zapret2: nfqws2 switched on"; }
	nfq_run && return 0
	say "zapret2 is not running: starting it"
	"$EXE_DIR/safe-apply.sh" apply 0 start >> "$LITE_LOG" 2>&1
	nfq_run
}

REPAIR=/tmp/zapret2.d/lite.repair

repair_busy()
{
	local pid
	[ -s "$REPAIR.pid" ] && read -r pid < "$REPAIR.pid" || return 1
	case "$pid" in ''|*[!0-9]*) return 1 ;; esac
	[ -r "/proc/$pid/cmdline" ] && tr '\000' '\n' < "/proc/$pid/cmdline" | grep -Fxq _repair
}

repair_state()
{
	printf 'repair|%s|%s|%s\n' "$1" "$2" "$3" > "$REPAIR.new" && mv "$REPAIR.new" "$REPAIR"
}

repair()
{
	local id=$1
	trap 'rm -f "$REPAIR.pid" "$REPAIR.report" "$REPAIR.log"' EXIT
	if [ "$id" != dns-encrypted ]; then
		if ! "$DIAG" fix "$id" > "$REPAIR.log" 2>&1; then
			repair_state "$id" failed "$(tail -n 2 "$REPAIR.log" | tr '\n|' '  ' | cut -c1-240)"
			return 1
		fi
	fi
	repair_state "$id" checking
	if ! "$DIAG" health > "$REPAIR.report" 2>/dev/null || ! grep -Fxq '### done' "$REPAIR.report"; then
		repair_state "$id" unchecked
		return 1
	fi
	mkdir -p "$LITE_DIR" && awk '/^@(crit|warn)\|/' "$REPAIR.report" > "$LITE_HEALTH.new" &&
		mv "$LITE_HEALTH.new" "$LITE_HEALTH" || { repair_state "$id" unchecked; return 1; }
	if awk -F'|' -v id="$id" '$3==id {found=1} END{exit !found}' "$LITE_HEALTH"; then
		repair_state "$id" remains
	else
		repair_state "$id" done
	fi
}

begin_repair()
{
	case "$1" in start|restart|offload|pin|kmod|ipv6|podkop|dns-encrypted) ;; *) return 2 ;; esac
	mkdir -p /tmp/zapret2.d || return 1
	exec 9>"$REPAIR.lock"
	flock -n 9 && ! running && ! repair_busy || { echo "ERROR: busy"; return 3; }
	repair_state "$1" applying || return 1
	rm -f "$REPAIR.pid"
	LITE_REPAIR=1 start-stop-daemon -S -b -m -p "$REPAIR.pid" -x /bin/sh -- "$EXE_DIR/lite.sh" _repair "$1" 9>&- ||
		{ repair_state "$1" failed; return 1; }
	local i
	for i in 1 2 3; do
		repair_busy && return 0
		grep -q '|applying|' "$REPAIR" || return 0
		sleep 1
	done
	repair_state "$1" failed
	return 1
}

health()
{
	: > "$LITE_HEALTH"
	[ -x "$DIAG" ] || return 0
	"$DIAG" health 2>/dev/null | grep -E '^@(crit|warn)\|' > "$LITE_HEALTH"
	grep -qE '^@crit\|(notinstalled|nokmod)\|' "$LITE_HEALTH" && return 1
	return 0
}

select_run()
{
	local st f
	if ! "$AT" start "$1" "$2" "$3" "$4" "$5" 2 0 1 catalog "$LITE_CDN" fast catalog "" "$LITE_CHECKS" >> "$LITE_LOG" 2>&1; then
		return 1
	fi
	while :; do
		sleep ${LITE_POLL:-5}
		st=$( "$AT" status catalog 2>/dev/null )
		echo "$st" | grep -q '^state: running' || break
		echo "select|$( date +%s )|$( echo "$st" | sed -n 's/^stage: //p' | head -n 1 )" > "$LITE_ST"
	done
	f=$( echo "$st" | sed -n 's/^files: //p' | head -n 1 )
	echo "$st" | grep -q '^state: finished' && [ -s "$f.res" ] || return 2
	LITE_F=$f.res
	return 0
}

# Keep the measurements and per-profile diagnostics of the other runs.
merge_results()
{
	awk -F'|' -v L=" $1 " '{ p = ($1 ~ /^#/ ? $2 : $1); if (!index(L, " " p " ")) print }' "$LITE_RES" > "$LITE_RES.new" &&
		cat "$LITE_F" >> "$LITE_RES.new" && mv -f "$LITE_RES.new" "$LITE_RES"
}

retry_profiles()
{
	local group
	group=$(echo "$1" | tr ' ' ',')
	stage select "measuring more strategies for $1"
	if select_run "$group" "$2" "$3" "$4" standard; then
		merge_results "$1" || say "could not save the second run for $1"
	else
		say "the second run for $1 did not finish"
	fi
}

do_run()
{
	local only=$1 p n t g q plist empty c f
	echo $$ > $LITE_PID
	: > "$LITE_LOG"
	rm -f "$REPAIR"
	mkdir -p "$LITE_DIR"; rm -f "$LITE_VERIFY"
	stage service "checking that zapret2 runs"
	service_up || say "zapret2 did not start: the selection measures in its own test copies, the result is applied all the same"
	stage health "checking the router"
	if ! health; then
		stage failed "the router cannot run the bypass yet: see what was found"
		rm -f $LITE_PID
		return 1
	fi
	if [ "$(uci -q get "$ZAPRET_CFG_SEC.CATALOG_ENABLE")" = 1 ]; then
		stage update "updating the strategy catalogs"
		if [ -x "$CATALOG" ]; then
			if ! "$CATALOG" update > /tmp/zapret2.d/lite.cat 2>&1; then
				f=$( awk '$1 == "FAIL" { sub(/:$/, "", $2); printf "%s%s", (n++ ? ", " : ""), $2 }' /tmp/zapret2.d/lite.cat )
				if grep -q '^OK ' /tmp/zapret2.d/lite.cat && [ -n "$f" ]; then
					say "the catalogs were updated except: $f (the strategies they gave before are used)"
				else
					say "the catalogs could not be downloaded (GitHub blocked or no connection?): the strategies already on the router are used"
				fi
			fi
			cat /tmp/zapret2.d/lite.cat >> "$LITE_LOG"; rm -f /tmp/zapret2.d/lite.cat
		fi
	fi
	plist=${only:-$( profiles )}
	t=$( tls_doms ); g=$( doms google "$LITE_GOOGLE" ); q=$( doms quic "$LITE_QUIC" )
	stage select "measuring the strategies on the sites"
	c=$( echo $plist | tr ' ' ',' )
	if ! select_run "$c" "$t" "$g" "$q" "${LITE_LEVEL:-quick}"; then
		stage failed "the selection did not finish"
		rm -f $LITE_PID
		return 1
	fi
	if [ -n "$only" ] && [ -s "$LITE_RES" ]; then
		merge_results "$plist" || { stage failed "could not save the selection"; rm -f "$LITE_PID"; return 1; }
	else
		cp -f "$LITE_F" "$LITE_RES"
		: > "$LITE_POS"
	fi
	if [ "${LITE_LEVEL:-quick}" = quick ]; then
		empty=
		for p in $plist; do
			[ "$( row_n "$p" )" -ge 1 ] && continue
			if [ "$p" = google ]; then
				retry_profiles google "$t" "$g" "$q"
			else
				empty="$empty $p"
			fi
		done
		[ -z "$empty" ] || retry_profiles "${empty# }" "$t" "$g" "$q"
	fi
	for p in $plist; do
		n=$( row_n $p )
		if [ "$n" -ge 1 ]; then
			pos_set $p 1
			keep_cur $p && say "the $p profile: the strategy in use is as good as the best one found - kept"
		else pos_set $p 0; say "the $p profile: no strategy opened its sites, left as it is"; fi
	done
	if [ -z "$only" ] && [ -x "$DIAG" ]; then
		stage youtube "YouTube: everything automatic"
		"$DIAG" skipcache mode others auto >> "$LITE_LOG" 2>&1
		"$DIAG" skipcache hide auto >> "$LITE_LOG" 2>&1
		"$DIAG" ytauto on >> "$LITE_LOG" 2>&1
		"$DIAG" fastfail self on >> "$LITE_LOG" 2>&1
	fi
	stage apply "applying the best strategies"
	if ! apply_set; then
		sync_positions
		stage failed "the selected strategies were refused"
		rm -f $LITE_PID
		return 1
	fi
	if [ -z "$only" ] && [ -x "$TG" ]; then
		# With no explicit Worker or domain the relay selects public servers.
		"$TG" on >> "$LITE_LOG" 2>&1 || say "Telegram: relay not ready, see the Telegram page"
	fi
	lite_on
	stage verify "checking the sites with the new strategies"
	verify
	stage done "done"
	rm -f $LITE_PID
	return 0
}

what_profiles()
{
	case "$1" in
		youtube) echo "google quic" ;;
		google|quic) echo "$1" ;;
		sites)   echo "tls" ;;
		discord) echo "voice vtls" ;;
		''|all)  echo "$LITE_ALL" ;;
		*) return 1 ;;
	esac
}

do_next()
{
	local p n m moved= list
	running && { echo "ERROR: the setup is still running"; return 3; }
	[ -s "$LITE_RES" ] || { echo "ERROR: nothing measured yet: run the setup first"; return 1; }
	lite_check
	[ -s "$LITE_OFF" ] && { echo "ERROR: Lite mode is off: what it set up was changed outside it. Run the setup again."; return 6; }
	list=$( what_profiles "$1" ) || { echo "ERROR: say what does not work: google, quic, youtube, sites, discord or all"; return 2; }
	for p in $list; do
		n=$( pos $p ); m=$( row_n $p )
		[ "$m" -ge 1 ] || continue
		if [ "$n" -lt "$m" ]; then pos_set $p $(( n + 1 )); moved=1; [ "$1" = youtube ] && break; fi
	done
	[ -n "$moved" ] || { echo "no other strategy was measured for it: run the setup again"; return 4; }
	: > "$LITE_LOG"
	say "something does not work (${1:-all}): the next strategy of the last run"
	date +%s > $LITE_BUSY
	apply_set || { sync_positions; lite_on; echo "ERROR: the next strategies were refused, the config is as it was"; return 5; }
	lite_on
	verify_bg
	echo "applied"
	return 0
}

do_add()
{
	local d=$( echo "$1" | tr 'A-Z' 'a-z' | sed 's#^https\{0,1\}://##; s#/.*$##' )
	valid_dom "$d" || { echo "ERROR: not a site name: $1"; return 2; }
	running && { echo "ERROR: the setup is still running"; return 3; }
	mkdir -p "$LITE_DIR"
	{ cat "$LITE_SITES" 2>/dev/null; echo "$d"; } | awk 'NF && !s[$0]++' | tail -n 12 > "$LITE_SITES.new"
	mv -f "$LITE_SITES.new" "$LITE_SITES"
	echo "added: $d"
	return 0
}

do_status()
{
	local p n m
	lite_check
	if [ -s "$LITE_ON" ]; then echo "lite|on"; elif [ -s "$LITE_OFF" ]; then echo "lite|off|$( cat "$LITE_OFF" )"; else echo "lite|new"; fi
	if running; then echo "run|running"; else echo "run|idle"; fi
	[ -s "$LITE_ST" ] && echo "stage|$( cat "$LITE_ST" )"
	[ -s "$LITE_RES" ] && echo "measured|$( date -r "$LITE_RES" +%s 2>/dev/null )"
	if nfq_run; then echo "service|running"; else echo "service|stopped"; fi
	for p in $( profiles ); do
		m=$( row_n $p ); n=$( pos $p )
		echo "profile|$p|$n|$m|$( cur $p )"
		if [ "$m" = 0 ] && [ -s "$LITE_RES" ] && ! grep -q "^$p|" "$LITE_RES"; then
			echo "untested|$p"
		fi
	done
	[ -s "$LITE_VERIFY" ] && echo "verify|$( cat "$LITE_VERIFY" )"
	[ -s "$LITE_SITES" ] && echo "sites|$( tr '\n' ',' < "$LITE_SITES" | sed 's/,$//' )"
	if [ -s "$REPAIR" ]; then
		if grep -Eq '\|(applying|checking)\|' "$REPAIR" && ! repair_busy && (flock -n 9) 9>"$REPAIR.lock"; then
			echo "repair|$(cut -d'|' -f2 "$REPAIR")|unchecked|"
		else
			cat "$REPAIR"
		fi
	fi
	[ -s "$LITE_HEALTH" ] && cat "$LITE_HEALTH"
	"$EXE_DIR/safe-apply.sh" saved 2>/dev/null | grep -q '^prev|' && echo "rollback|1"
	return 0
}

start_bg()
{
	repair_busy && { echo "ERROR: busy"; return 3; }
	running && { echo "ERROR: the setup is already running"; return 3; }
	[ -x "$AT" ] || { echo "ERROR: the strategy tools are not installed"; return 1; }
	[ -x "$ZAPRET_BASE/nfq2/nfqws2" ] || { echo "ERROR: zapret2 is not installed: Service - Update installs it"; return 1; }
	"$AT" status 2>/dev/null | grep -q '^state: running' && { echo "ERROR: a strategy selection is running already"; return 3; }
	if [ -n "$LITE_FG" ]; then do_run "$1"; return $?; fi
	start-stop-daemon -S -b -x "$0" -- _run "$1" 2>/dev/null || return 1
	echo "started"
}

case "$1" in
	next|add|rollback) repair_busy && { echo "ERROR: busy"; exit 3; } ;;
esac
case "$1" in
	repair)
		begin_repair "$2" || exit $?
		;;
	_repair)
		[ "$LITE_REPAIR" = 1 ] || exit 1
		repair "$2" || exit $?
		;;
	start)
		start_bg "" || exit $?
		;;
	_run)
		do_run "$2"
		;;
	next)
		do_next "$2" || exit $?
		;;
	add)
		do_add "$2" || exit $?
		start_bg tls || exit $?
		;;
	forget)
		rm -f "$LITE_SITES"
		echo "the added sites are forgotten"
		;;
	rollback)
		running && { echo "ERROR: the setup is still running"; exit 3; }
		lite_check; date +%s > $LITE_BUSY
		"$EXE_DIR/safe-apply.sh" rollback || { rc=$?; rm -f $LITE_BUSY; exit $rc; }
		sync_positions
		[ -s "$LITE_OFF" ] && rm -f $LITE_BUSY || lite_on
		verify_bg
		;;
	abort)
		"$AT" abort >/dev/null 2>&1
		[ -f $LITE_PID ] && kill "$( cat $LITE_PID 2>/dev/null )" 2>/dev/null
		rm -f $LITE_PID
		echo "aborted|$( date +%s )|stopped by hand" > "$LITE_ST"
		echo "aborted"
		;;
	status)
		do_status
		;;
	_keep)
		keep_cur "$2" && echo kept || echo first
		;;
	_on)
		lite_on
		;;
	log)
		tail -n "${LITE_TAIL:-200}" "$LITE_LOG" 2>/dev/null
		;;
	*)
		echo "usage: lite.sh start|status|next [google|quic|youtube|sites|discord|all]|add <site>|forget|rollback|abort|log"; exit 2 ;;
esac
exit 0
