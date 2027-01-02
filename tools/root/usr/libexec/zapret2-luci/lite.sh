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

# Row numbers always refer to the unfiltered saved list, including manual choices.
choices()
{
	[ -s "$LITE_RES" ] || return 0
	awk -F'|' -v P="$1" -v reject="$LITE_DIR/lite.rejected" '
		function rest(i, v) { v=$i;while(++i<=NF)v=v "|" $i;return v }
		BEGIN {while ((getline line < reject)>0) if(index(line,P "|")==1) failed[substr(line,length(P)+2)]=1;close(reject)}
		$1==P && $2+0>0 && $5!="baseline" {
			s=rest(6); if(s=="" || seen[s]++) next
			order[++n]=s; ok[s]=$2; total[s]=$3
		}
		$1=="#fast" {fast=1}
		$2!=P {next}
		$1=="#confirmed" {confirmed[rest(3)]=1; finals=1}
		$1=="#sites" && $3!=$4 {weak[rest(5)]=1}
		$1=="#hardmix" && $4>0 && $3/$4<0.8 {weak[rest(12)]=1}
		$1=="#family" {family[rest(5),$3]=$4; if($4=="ok") usable[$3]=1}
		$1=="#endurance" {long[rest(4)]=$3}
		$1=="#throttle" {limited[rest(3)]=1}
		$1=="#vcheck" {video[rest(8)]=$3}
		$1=="#video" {score[rest(7)]=$3}
		$1=="#browser" || $1=="#1620" {if($3!=$4)weak[rest(5)]=1}
		$1=="#player" && ($3!=$4 || $5!=$6) {weak[rest(7)]=1}
		END {for(i=1;i<=n;i++){
			s=order[i]; q="ok"
			if(ok[s]!=total[s] || weak[s] || ((fast || finals) && !confirmed[s])) q="partial"
			if(video[s]~/^(timeout|unstable|error)$/ || long[s]=="stall") q="stall"
			if(video[s]=="limited" || long[s]=="limited" || family[s,4]=="limited" || family[s,6]=="limited" || limited[s]) q="limited"
			if(q=="ok" && usable[6] && family[s,6]=="unknown") q="ipv6"
			if(failed[s]) q="refused"
			print i "|" q "|" ok[s] "|" total[s] "|" family[s,4] "|" family[s,6] "|" long[s] "|" score[s] "|" s
		}}' "$LITE_RES"
}

best_pos()
{
	choices "$1" | awk -F'|' '$2=="ok" {if(!first)first=$1;if($8+0>top){top=$8;best=$1}}
		END {if(first) print best?best:first}'
}

blocked()
{
	[ -s "$LITE_OFF" ] || return 1
	case ",$(cut -d'|' -f2 "$LITE_OFF")," in *",$1,"*|*,settings,*) return 0 ;; esac
	return 1
}

remember()
{
	local key=$1 value=$2
	{ grep -v "^$key|" "$LITE_DIR/lite.stable" 2>/dev/null; echo "$key|$value"; } > "$LITE_DIR/lite.stable.new" &&
		mv "$LITE_DIR/lite.stable.new" "$LITE_DIR/lite.stable"
}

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

lite_on()
{
	local p rest=
	mkdir -p "$LITE_DIR"
	if [ -n "$1" ] && [ -s "$LITE_OFF" ]; then
		for p in $(cut -d'|' -f2 "$LITE_OFF" | sed "s/settings/$LITE_ALL/g" | tr ',' ' '); do
			case " $1 " in *" $p "*) ;; *) rest="$rest${rest:+,}$p" ;; esac
		done
	fi
	fp > "$LITE_ON.new" && mv -f "$LITE_ON.new" "$LITE_ON"
	if [ -n "$rest" ]; then echo "$(date +%s)|$rest" > "$LITE_OFF"; else rm -f "$LITE_OFF"; fi
	rm -f $LITE_BUSY
}

lite_check()
{
	local what= p n s
	running && return 0
	busy && return 0
	if [ ! -s "$LITE_ON" ]; then
		[ ! -s "$LITE_POS" ] || [ ! -s "$LITE_RES" ] || {
			for p in $LITE_ALL; do
				blocked "$p" && continue
				n=$( pos $p ); [ "$n" -ge 1 ] || continue
				s=$( rows $p | sed -n "${n}p" | tr -s ' ' )
				[ -z "$s" ] || [ "$s" = "$( cur $p )" ] || what="$what${what:+,}$p"
			done
			if [ -n "$what" ]; then
				[ ! -s "$LITE_OFF" ] || what="$(cut -d'|' -f2 "$LITE_OFF"),$what"
				echo "$( date +%s )|$what" > "$LITE_OFF"
			fi
			fp > "$LITE_ON.new.$$" && mv -f "$LITE_ON.new.$$" "$LITE_ON"
		}
		return 0
	fi
	fp > /tmp/zapret2.d/lite.fp.$$
	if ! cmp -s /tmp/zapret2.d/lite.fp.$$ "$LITE_ON"; then
		what=$( awk -F'|' 'NR == FNR { a[$1] = $0; next } a[$1] != $0 { printf "%s%s", (n++ ? "," : ""), $1 }' "$LITE_ON" /tmp/zapret2.d/lite.fp.$$ )
		if [ -s "$LITE_OFF" ]; then
			what=$(echo "$(cut -d'|' -f2 "$LITE_OFF"),$what" | awk -F, '{for(i=1;i<=NF;i++) if($i!="" && !seen[$i]++) printf "%s%s",n++?",":"",$i}')
		fi
		echo "$( date +%s )|${what:-settings}" > "$LITE_OFF"
		mv -f /tmp/zapret2.d/lite.fp.$$ "$LITE_ON"
		zap_log "Lite mode: profiles paused after external changes: ${what:-settings}"
	fi
	rm -f /tmp/zapret2.d/lite.fp.$$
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
			if (ok[1]*t[ci] > ok[ci]*t[1] || sites(1)>sites(ci)) {print 0;exit}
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

reject_choice()
{
	local line="$1|$2"
	grep -qxF -- "$line" "$LITE_DIR/lite.rejected" 2>/dev/null || echo "$line" >> "$LITE_DIR/lite.rejected"
}

apply_set()
{
	local p s n old list= expected= actual rc=0 selected= last= count=0
	old=$(uci -q get "$ZAPRET_CFG_SEC.NFQWS2_OPT")
	for p in $1; do
		n=$(pos "$p")
		if [ "$n" = 0 ] && [ "$mode" = stable ]; then
			s=$(sed -n "s/^$p|//p" "$LITE_DIR/lite.stable")
		else
			[ "$n" -ge 1 ] || continue
			s=$(rows "$p" | sed -n "${n}p")
		fi
		[ -n "$s" ] || continue
		[ "$(echo "$s" | tr -s ' ')" = "$(cur "$p")" ] && continue
		if ! "$AT" render "$p" "$s" uci > /tmp/zapret2.d/lite.opt 2>> "$LITE_LOG"; then
			reject_choice "$p" "$s"; reason="cannot render $p"; rc=1; break
		fi
		if ! put_opt /tmp/zapret2.d/lite.opt; then reason="cannot save $p"; rc=1; break; fi
		list="$list $p"; last=$p; selected=$s; count=$((count+1))
	done
	rm -f /tmp/zapret2.d/lite.opt
	if [ "$rc" = 0 ] && [ -z "$list" ]; then say "nothing to change: the strategies in use are the chosen ones"; return 0; fi
	if [ "$rc" = 0 ]; then
		case " $list " in
			*" google "*)
				if [ -n "$("$AT" check-order)" ]; then
					rc=1; reason="unrestricted TLS profile precedes Google"
				fi ;;
		esac
		expected=$("$AT" actions | tr -s ' ')
		for p in $list; do
			n=$(pos "$p")
			if [ "$n" = 0 ]; then s=$selected; else s=$(rows "$p" | sed -n "${n}p"); fi
			echo "$expected" | grep -Fxq -- "$(echo "$p|$s" | tr -s ' ')" || {
				reject_choice "$p" "$s"; rc=1; reason="profile mismatch ($p)"; break
			}
		done
	fi
	if [ "$rc" = 0 ]; then
		"$EXE_DIR/safe-apply.sh" apply 0 reload 8>&- >> "$LITE_LOG" 2>&1 || rc=$?
		if [ "$rc" = 0 ]; then
			actual=$("$AT" actions config | tr -s ' ')
			if [ -n "$actual" ] && [ "$actual" = "$expected" ]; then say "applied:$list"; return 0; fi
			reason="active profiles differ from the selection"; rc=15
		else
			reason=$(grep '^ERROR:' "$LITE_LOG" | tail -n1 | cut -c8-190)
			reason=${reason:-"safe apply failed ($rc)"}
		fi
	fi
	# Do not blame an individual strategy for a failed batch or transient busy state.
	case "$rc:$count" in
		11:1|14:1|15:1) reject_choice "$last" "$selected" ;;
	esac
	uci set "$ZAPRET_CFG_SEC.NFQWS2_OPT=$old" && uci commit "$ZAPRET_CFG_NAME" || reason="$reason; UCI restore failed"
	if [ "$rc" = 15 ]; then
		"$EXE_DIR/safe-apply.sh" apply 0 reload 8>&- >> "$LITE_LOG" 2>&1 || reason="$reason; restore failed"
	fi
	say "$reason"; return 1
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
	local d list ok=0 n=0 bad= rejected= result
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
	rejected=$(awk '$3=="REJECTED" {printf "%s%s", s, $1; s=","}' /tmp/zapret2.d/lite.v.* 2>/dev/null)
	bad=$( cat /tmp/zapret2.d/lite.v.* 2>/dev/null | awk '$2 == "fail" && $3 != "REJECTED" { printf "%s%s", s, $1; s = "," }' )
	rm -f /tmp/zapret2.d/lite.v.*
	echo "$( date +%s )|$ok|$n|$bad${rejected:+|$rejected}" > "$LITE_VERIFY"
	say "after it: $ok of $n sites open${bad:+, not opening: $bad}${rejected:+, HTTP 400 (unknown): $rejected}"
}

verify_bg() { if [ -n "$LITE_FG" ]; then verify; else ( verify ) 8>&- </dev/null >/dev/null 2>&1 & fi; }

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
	local st f warning shown=
	if ! "$AT" start "$1" "$2" "$3" "$4" "$5" 2 0 1 catalog "$LITE_CDN" fast catalog "" "$LITE_CHECKS" >> "$LITE_LOG" 2>&1; then
		return 1
	fi
	while :; do
		sleep ${LITE_POLL:-5}
		st=$( "$AT" status catalog 2>/dev/null )
		warning=$(echo "$st" | sed -n 's/^dns-warning: //p' | tr '\n|' '  ')
		if [ -n "$warning" ] && [ -z "$shown" ]; then
			say "WARNING: $warning"
			shown=1
		fi
		echo "$st" | grep -q '^state: running' || break
		echo "select|$( date +%s )|$( echo "$st" | sed -n 's/^stage: //p' | head -n 1 )${warning:+ ⚠ $warning}" > "$LITE_ST"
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
	stage select "$5: $1"
	if select_run "$group" "$2" "$3" "$4" "$5"; then
		# Keep a proven Quick result if a wider scan yields none.
		local p wider= old=$LITE_RES
		for p in $1; do
			LITE_RES=$LITE_F
			if [ -n "$(best_pos "$p")" ]; then
				wider="$wider $p"
			else
				LITE_RES=$old
				[ -n "$(best_pos "$p")" ] || wider="$wider $p"
			fi
			LITE_RES=$old
		done
		if [ -n "$wider" ]; then
			awk -F'|' -v L=" $wider " '{p=($1~/^#/?$2:$1);if(index(L," " p " ")) print}' "$LITE_F" > /tmp/zapret2.d/lite.wider || return 1
			LITE_F=/tmp/zapret2.d/lite.wider
			merge_results "${wider# }" || return 1
		fi
	else
		say "the $5 run for $1 did not finish"; return 1
	fi
}

do_run()
{
	local only=$1 p n t g q plist empty c f level reason mode= scan=${LITE_LEVEL:-quick}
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
		cp -f "$LITE_F" "$LITE_RES.new" && mv -f "$LITE_RES.new" "$LITE_RES" || { stage failed "cannot save results"; rm -f "$LITE_PID"; return 1; }
		: > "$LITE_POS"
	fi
	# Only a new measurement of a profile clears its failed candidates.
	if [ -s "$LITE_DIR/lite.rejected" ]; then
		awk -F'|' -v p=" $plist " '!index(p," " $1 " ")' "$LITE_DIR/lite.rejected" > "$LITE_DIR/lite.rejected.new" &&
			mv "$LITE_DIR/lite.rejected.new" "$LITE_DIR/lite.rejected"
	fi
	for level in standard force; do
		[ "$scan" = force ] && break
		[ "$scan" = standard ] && [ "$level" = standard ] && continue
		empty=
		for p in $plist; do
			grep -q "^$p|" "$LITE_RES" || continue
			grep -Eq "^#(limited|allopen)\\|$p\\|" "$LITE_RES" && continue
			# One reliable Quick hit still leaves no fallback. Stop at Standard
			# if at least one good candidate remains.
			n=$(choices "$p" | awk -F'|' '$2=="ok" {n++} END{print n+0}')
			[ "$n" -lt 2 ] || continue
			[ "$level" != force ] || [ "$n" = 0 ] || continue
			empty="$empty $p"
		done
		[ -n "$empty" ] || break
		retry_profiles "${empty# }" "$t" "$g" "$q" "$level" || break
	done
	for p in $plist; do
		keep_cur "$p" && say "the $p profile: the strategy in use is as good as the best one found - kept"
		n=$(best_pos "$p")
		if [ -n "$n" ]; then
			pos_set "$p" "$n"
		else
			pos_set "$p" 0
			say "the $p profile: no reliable candidate, left unchanged"
		fi
	done
	if [ -z "$only" ] && [ -x "$DIAG" ]; then
		stage youtube "YouTube: everything automatic"
		"$DIAG" skipcache mode others auto >> "$LITE_LOG" 2>&1
		"$DIAG" skipcache hide auto >> "$LITE_LOG" 2>&1
		"$DIAG" ytauto on >> "$LITE_LOG" 2>&1
		"$DIAG" fastfail self on >> "$LITE_LOG" 2>&1
	fi
	stage apply "applying the best strategies"
	if ! apply_set "$plist"; then
		sync_positions
		lite_on "$only"
		stage failed "the selected strategies were refused ($reason)"
		rm -f $LITE_PID
		return 1
	fi
	if [ -z "$only" ] && [ -x "$TG" ]; then
		# With no explicit Worker or domain the relay selects public servers.
		"$TG" on >> "$LITE_LOG" 2>&1 || say "Telegram: relay not ready, see the Telegram page"
	fi
	lite_on "$only"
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
		tls|google|quic|voice|vtls) echo "$1" ;;
		sites)   echo "tls" ;;
		discord) echo "voice vtls" ;;
		''|all)  echo "$LITE_ALL" ;;
		*) return 1 ;;
	esac
}

do_next()
{
	local p n m moved= list mode=$2 num=$3 target s eligible reason
	running && { echo "ERROR: the setup is still running"; return 3; }
	[ -s "$LITE_RES" ] || [ "$mode" = stable ] || { echo "ERROR: nothing measured yet: run the setup first"; return 1; }
	lite_check
	list=$( what_profiles "$1" ) || return 2
	case "$mode" in
		pick|stable|save|prev) case "$1" in tls|google|quic|voice|vtls) ;; *) return 2 ;; esac ;;
	esac
	for p in $list; do
		blocked "$p" && { echo "ERROR: Lite mode is off for $p. Resume saved results first."; return 6; }
	done
	for p in $list; do
		n=$(pos "$p"); m=$(row_n "$p")
		[ "$m" -gt 0 ] || [ "$mode" = stable ] || continue
		eligible=$(choices "$p")
		case "$mode" in
			save)
				[ "$n" -gt 0 ] || return 4
				s=$(cur "$p")
				[ -n "$s" ] && [ "$s" = "$(rows "$p" | sed -n "${n}p")" ] || return 4
				remember "$p" "$s"; return $? ;;
			stable)
				s=$(sed -n "s/^$p|//p" "$LITE_DIR/lite.stable" 2>/dev/null)
				[ -n "$s" ] || return 4
				target=$(rows "$p" | grep -nxF -- "$s" | head -n1 | cut -d: -f1)
				target=${target:-0} ;;
			pick)
				case "$num" in ''|*[!0-9]*|0*) return 2 ;; esac
				[ "$num" -le "$m" ] 2>/dev/null || return 2
				target=$num ;;
			*)
				target=$(echo "$eligible" | awk -F'|' -v pos="$n" -v m="$m" -v backwards="$mode" '
					$2=="ok" {good[$1]=1}
					END {for(i=1;i<=m;i++){
						j=(backwards=="prev" ? (pos?pos:1)-i : pos+i)
						j=(j+m-1)%m+1
						if(j!=pos && good[j]) {print j;exit}
					}}')
				[ -n "$target" ] || continue ;;
		esac
		[ "$target" != "$n" ] || [ "$target" = 0 ] || continue
		pos_set "$p" "$target"
		moved="$moved $p"
		[ "$1" = youtube ] && break
	done
	[ -n "$moved" ] || { echo "no other strategy is ready. Choose a measured entry or recheck this profile."; return 4; }
	: > "$LITE_LOG"
	say "changing $moved from saved measurements"
	date +%s > $LITE_BUSY
	if ! apply_set "$moved"; then
		sync_positions; lite_on "$moved"
		echo "ERROR: $reason"
		return 5
	fi
	lite_on "$moved"
	verify_bg
	echo "applied"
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
	if [ -s "$LITE_OFF" ]; then echo "lite|off|$( cat "$LITE_OFF" )"; elif [ -s "$LITE_ON" ]; then echo "lite|on"; else echo "lite|new"; fi
	if running; then echo "run|running"; else echo "run|idle"; fi
	[ -s "$LITE_ST" ] && echo "stage|$( cat "$LITE_ST" )"
	[ -s "$LITE_RES" ] && echo "measured|$( date -r "$LITE_RES" +%s 2>/dev/null )"
	if nfq_run; then echo "service|running"; else echo "service|stopped"; fi
	for p in $( profiles ); do
		m=$( row_n $p ); n=$( pos $p )
		echo "profile|$p|$n|$m|$( cur $p )"
		grep -q "^$p|" "$LITE_DIR/lite.stable" 2>/dev/null && echo "stable|$p"
		grep -q "^#limited|$p|" "$LITE_RES" 2>/dev/null && echo "limited|$p"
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
	start-stop-daemon -S -b -x "$0" -- _run "$1" 8>&- 2>/dev/null || return 1
	echo "started"
}

case "$1" in
	start|next|prev|pick|stable|save|resume|rescan|add|rollback)
		repair_busy && { echo "ERROR: busy"; exit 3; }
		exec 8>/tmp/zapret2.d/lite.action.lock
		flock -n 8 || { echo "ERROR: busy"; exit 3; }
		;;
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
	next|prev|pick|stable|save|resume|rescan|choices)
		case "$2" in tls|google|quic|voice|vtls) ;; *) [ "$1" = next ] || exit 2 ;; esac
		case "$1" in
			choices) choices "$2"; exit 0 ;;
			rescan) start_bg "$2" || exit $? ;;
			resume)
				running && exit 3
				[ -s "$LITE_RES" ] || exit 1
				lite_check; sync_positions || exit 1; lite_on "$2"
				;;
			*) do_next "$2" "$1" "$3" || exit $? ;;
		esac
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
		"$EXE_DIR/safe-apply.sh" rollback 8>&- || { rc=$?; rm -f $LITE_BUSY; exit $rc; }
		sync_positions
		lite_on "rollback"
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
		echo "usage: lite.sh start|status|next|prev|pick|stable|save|resume|rescan|choices [tls|google|quic|voice|vtls] [index]|add <site>|forget|rollback|abort|log"; exit 2 ;;
esac
exit 0
