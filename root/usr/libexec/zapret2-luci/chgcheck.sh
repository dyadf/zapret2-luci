#!/bin/sh

EXE_DIR=$(cd "$(dirname "$0")" 2>/dev/null || exit 1; pwd)
[ -f "$EXE_DIR/comfunc.sh" ] || { echo "ERROR: file $EXE_DIR/comfunc.sh not found!"; exit 1; }
. $EXE_DIR/comfunc.sh

CHG=${CHG_STATE:-/tmp/zapret2.d/chg}
CHG_DEF="www.youtube.com youtubei.googleapis.com youtube.googleapis.com discord.com x.com www.instagram.com www.facebook.com rutracker.org"
CHG_WAIT=${CHG_WAIT:-15}
CHG_KEEP=86400

chg_domains()
{
	local d out=
	if [ -n "$CHG_DOMAINS" ]; then echo $CHG_DOMAINS; return; fi
	for d in $CHG_DEF $( uci -q get $ZAPRET_CFG_SEC.WATCH_DOMAINS | tr ',' ' ' ); do
		echo "$d" | grep -qE '^[A-Za-z0-9.-]{1,253}$' || continue
		case " $out " in *" $d "*) ;; *) out="$out $d" ;; esac
	done
	echo $out | tr ' ' '\n' | head -n 16 | tr '\n' ' '
}

chg_try()
{
	local t
	if [ -n "$CHG_PROBE" ]; then "$CHG_PROBE" "$1"; return; fi
	t=$( curl -4 -s -I -o /dev/null $CHG_CURL_OPT --connect-timeout 3 --max-time 4 -w '%{time_appconnect}' "https://$1/" 2>/dev/null )
	[ -n "$( echo "$t" | tr -d '0.,' )" ]
}

chg_measure()
{
	local tries=$1 out=$2 d i
	shift 2
	rm -f "$CHG".m.*
	for d in "$@"; do
		(
			i=0
			while [ $i -lt $tries ]; do
				i=$((i + 1))
				chg_try "$d" && { echo "$d ok"; exit 0; }
			done
			echo "$d fail"
		) > "$CHG.m.$( echo "$d" | md5sum | cut -c1-12 )" &
	done
	wait
	cat "$CHG".m.* 2>/dev/null > "$out"
	rm -f "$CHG".m.*
}

case "$1" in
	before)
		command -v curl >/dev/null 2>&1 || [ -n "$CHG_PROBE" ] || exit 0
		rm -f "$CHG.res" "$CHG.after"
		chg_measure 1 "$CHG.before" $( chg_domains )
		date +%s > "$CHG.when"
		exit 0
		;;
	after)
		[ -s "$CHG.before" ] || exit 0
		w=$( cat "$CHG.when" 2>/dev/null )
		sleep $CHG_WAIT
		[ "$( cat "$CHG.when" 2>/dev/null )" = "$w" ] || exit 0
		chg_measure 3 "$CHG.after" $( awk '$2 == "ok" { print $1 }' "$CHG.before" )
		[ "$( cat "$CHG.when" 2>/dev/null )" = "$w" ] || exit 0
		lost=$( awk '$2 == "fail" { printf "%s%s", s, $1; s = "," }' "$CHG.after" )
		echo "$w|$( grep -c ' ok$' "$CHG.before" )|$( grep -c ' ok$' "$CHG.after" )|$lost" > "$CHG.res"
		[ -n "$lost" ] && zap_log "after the config change these stopped opening: $lost (Service: Roll back the config)"
		exit 0
		;;
	start)
		[ -s "$CHG.before" ] || exit 0
		if [ -n "$CHG_FG" ]; then "$0" after; else start-stop-daemon -S -b -x "$0" -- after 2>/dev/null; fi
		exit 0
		;;
	clear)
		rm -f "$CHG.res" "$CHG.before" "$CHG.after" "$CHG.when"
		exit 0
		;;
	status)
		w=$( cat "$CHG.when" 2>/dev/null )
		[ -n "$w" ] || exit 0
		[ $(( $( date +%s ) - w )) -lt $CHG_KEEP ] || exit 0
		if [ -s "$CHG.res" ]; then echo "done|$( cat "$CHG.res" )"
		elif [ -s "$CHG.before" ]; then echo "watching|$w|$( grep -c ' ok$' "$CHG.before" )||"; fi
		exit 0
		;;
	*)
		echo "usage: chgcheck.sh before|start|after|clear|status"; exit 2 ;;
esac
