#!/bin/sh

EXE_DIR=$(cd "$(dirname "$0")" 2>/dev/null || exit 1; pwd)
[ -f "$EXE_DIR/comfunc.sh" ] || { echo "ERROR: file $EXE_DIR/comfunc.sh not found!"; exit 1; }
. $EXE_DIR/comfunc.sh

# Cheap capability check before LuCI registers the DNS tab.
if [ "$1" = dns-platform ]; then
	if [ -f /etc/glversion ] || [ -f /etc/config/glconfig ] || [ -d /usr/share/glinet ] || ls /etc/init.d/gl_* >/dev/null 2>&1; then
		echo glinet
	elif [ -x "$EXE_DIR/encrypted-dns.sh" ]; then
		echo stock
	else
		echo lite
	fi
	exit 0
fi

LATEST_CACHE=/tmp/zapret2.d/latest.txt
LATEST_PID=/tmp/zapret2.d/latest.pid
BACKUP_FILE="$ZAPRET_BASE.prev.tar.gz"

v=
[ -x "$ZAPRET_BASE/nfq2/nfqws2" ] && v=$( "$ZAPRET_BASE/nfq2/nfqws2" --version 2>&1 | head -n 1 )
echo "NFQWS2_VERSION=$v"

age=
cur=$( head -n 1 "$ZAPRET_BASE/.zapret2-version" 2>/dev/null | tr -d ' \r\n' )
if [ -s "$LATEST_CACHE" ] && [ -n "$cur" ]; then
	was=$( sed -n 's/^Current installed version: //p' "$LATEST_CACHE" | head -n 1 | tr -d ' \r' )
	[ "$was" != "$cur" ] && rm -f "$LATEST_CACHE"
fi
if [ -s "$LATEST_CACHE" ]; then
	now=$( date +%s )
	ts=$( date -r "$LATEST_CACHE" +%s 2>/dev/null || echo "$now" )
	age=$(( (now - ts) / 60 ))
	echo "LATEST=$( sed -n 's/^Latest release tag: //p' "$LATEST_CACHE" | head -n 1 )"
	echo "LATEST_CMP=$( sed -n 's/^RESULT: (\(.\)).*/\1/p' "$LATEST_CACHE" | head -n 1 )"
	echo "LATEST_AGE=$age"
fi
if [ "$1" = "refresh" ] && { [ -z "$age" ] || [ "$age" -ge 360 ]; }; then
	if ! { [ -f $LATEST_PID ] && kill -0 "$( cat $LATEST_PID 2>/dev/null )" 2>/dev/null; }; then
		start-stop-daemon -S -b -m -p $LATEST_PID -x /bin/sh -- -c \
			"'$EXE_DIR/update-pkg.sh' -c > '$LATEST_CACHE.new' 2>&1 && grep -q '^RESULT:' '$LATEST_CACHE.new' && mv -f '$LATEST_CACHE.new' '$LATEST_CACHE'; rm -f '$LATEST_CACHE.new'" \
			>/dev/null 2>&1
		echo "LATEST_CHECKING=1"
	fi
fi

if [ -s "$BACKUP_FILE" ]; then
	b=$( tar xzf "$BACKUP_FILE" -O "$( basename "$ZAPRET_BASE" )/.zapret2-version" 2>/dev/null | head -n 1 | tr -d ' \r\n' )
	echo "BACKUP=${b:-unknown}"
fi

n=0
[ -f "$ZAPRET_BASE/ipset/zapret-hosts-auto.txt" ] && n=$( grep -cv '^[[:blank:]]*\(#\|$\)' "$ZAPRET_BASE/ipset/zapret-hosts-auto.txt" )
echo "AUTOHOST=$n"

uptime_s=$( cut -d. -f1 /proc/uptime )
hz=100
for p in $( pidof nfqws2 2>/dev/null ); do
	rss=$( awk '/^VmRSS:/ {print $2}' /proc/$p/status 2>/dev/null )
	start=$( awk '{print $22}' /proc/$p/stat 2>/dev/null )
	up=
	[ -n "$start" ] && up=$(( uptime_s - start / hz ))
	echo "DAEMON=$p ${rss:-?} ${up:-?}"
done

if [ -s /tmp/zapret2.d/watch.state ]; then
	echo "WATCH=$( awk -F'|' 'NR == 1 { printf "%s %s %s", $1, $2, $3; next } $2 != "OK" && $2 != "PROXY" { printf " %s", $1 }' /tmp/zapret2.d/watch.state )"
fi

podkop_dns_check()
{
	local t=$1 srv=$2 h p code
	case "$t" in
		udp|plain|'')
			h=${srv%:*}; p=53
			case "$srv" in *:*) p=${srv##*:} ;; esac
			case "$h" in
				127.*|localhost) ;;
				*) echo plain; return ;;
			esac
			case "$p" in ''|*[!0-9]*) echo noanswer; return ;; esac
			if ${STATUS_NSLOOKUP:-nslookup} -port=$p -timeout=2 example.com "$h" 2>/dev/null | awk '/^Name:/ { f = 1 } f && /^Address/ { ok = 1 } END { exit !ok }'; then
				echo ok
			else
				echo noanswer
			fi
			;;
		doh)
			command -v curl >/dev/null 2>&1 || { echo untested; return; }
			case "$srv" in */*) ;; *) srv="$srv/dns-query" ;; esac
			code=$( ${STATUS_CURL:-curl} -s --max-time 4 -o /dev/null -w '%{http_code}' -H 'accept: application/dns-message' \
				"https://$srv?dns=q80BAAABAAAAAAAAA3d3dwdleGFtcGxlA2NvbQAAAQAB" 2>/dev/null )
			[ "$code" = 200 ] && echo ok || echo noanswer
			;;
		*) echo untested ;;
	esac
}

if [ -f "${STATUS_PODKOP:-/etc/config/podkop}" ]; then
	PK_CACHE=${STATUS_PODKOP_CACHE:-/tmp/zapret2.d/podkop.chk}
	pt=$( ${STATUS_UCI:-uci} -q get podkop.settings.dns_type || ${STATUS_UCI:-uci} -q get podkop.main.dns_type )
	ps=$( ${STATUS_UCI:-uci} -q get podkop.settings.dns_server || ${STATUS_UCI:-uci} -q get podkop.main.dns_server )
	pt=$( echo "$pt" | tr -cd 'A-Za-z0-9' ); ps=$( echo "$ps" | tr -cd 'A-Za-z0-9.:/_-' )
	loc=$( ${STATUS_NETSTAT:-netstat -lnup} 2>/dev/null | awk '$1 ~ /^udp/ && $4 ~ /^127[.]0[.]0[.]1:[0-9]+$/ && $NF ~ /dnsproxy|https-dns-proxy|stubby|dnscrypt/ { sub(/^[0-9]*\//, "", $NF); print $4 "|" $NF; exit }' )
	if [ -z "$ps" ]; then
		pv=unset
	else
		pv=
		if [ -s "$PK_CACHE" ]; then
			now=$( date +%s ); ts=$( date -r "$PK_CACHE" +%s 2>/dev/null || echo 0 )
			[ $(( now - ts )) -lt 600 ] && pv=$( sed -n "s#^$pt|$ps|##p" "$PK_CACHE" | head -n 1 )
		fi
		if [ -z "$pv" ]; then
			pv=$( podkop_dns_check "$pt" "$ps" )
			echo "$pt|$ps|$pv" > "$PK_CACHE"
		fi
	fi
	if [ -z "$loc" ]; then
		prog=
		for d in dnsproxy https-dns-proxy stubby dnscrypt-proxy; do
			${STATUS_PIDOF:-pidof} $d >/dev/null 2>&1 && { prog=$d; break; }
		done
		if [ -n "$prog" ]; then
			case "$ps" in
				127.*:*) [ "$pv" = ok ] && loc="$ps|$prog" ;;
			esac
			if [ -z "$loc" ]; then
				for a in $( ${STATUS_NETSTAT:-netstat -lnu} 2>/dev/null | awk '$1 ~ /^udp/ && $4 ~ /^127[.]0[.]0[.]1:[0-9]+$/ && $4 !~ /:53$/ { print $4 }' | head -n 6 ); do
					[ "$( podkop_dns_check udp "$a" )" = ok ] && { loc="$a|$prog"; break; }
				done
			fi
		fi
	fi
	echo "PODKOP=${pt:--}|${ps:--}|${loc:-|}|$pv" | tr -d ' <>&"'
	src=$( ${STATUS_UCI:-uci} -q show podkop 2>/dev/null | awk -F= '
		!/^podkop\.[A-Za-z0-9_]+(\.[A-Za-z0-9_]+)?=/ { next }
		{ k = $1; v = substr($0, length(k) + 2); n = split(k, a, "."); s = a[2]; o = a[3] }
		n == 2 { if (!(s in seen)) { seen[s] = 1; order[++c] = s } typ[s] = v; next }
		o == "connection_type" || o == "mode" { gsub(/\047/, "", v); ct[s] = v }
		o == "community_lists" || o == "domain_list" { gsub(/\047 \047/, ",", v); gsub(/\047/, "", v); cl[s] = v }
		o == "user_domain_list_type" || o == "custom_domains_list_type" { gsub(/\047/, "", v); ut[s] = v }
		o == "user_domains" || o == "custom_domains" { ud[s] = gsub(/\047 \047/, "", v) + 1 }
		o == "user_domains_text" || o == "custom_domains_text" { ux[s] = length(v) }
		o == "local_domain_lists" || o == "custom_local_domains" { lo[s] = gsub(/\047 \047/, "", v) + 1 }
		o == "remote_domain_lists" || o == "custom_download_domains" { re[s] = gsub(/\047 \047/, "", v) + 1 }
		END { for (i = 1; i <= c; i++) { s = order[i]; if (s == "settings") continue
			printf "%s%s:%s:lists=%s:user=%s/%d/%d:local=%d:remote=%d", (p++ ? ";" : ""), s, ct[s], cl[s], ut[s], ud[s], ux[s], lo[s], re[s] } }' | tr -cd 'A-Za-z0-9_.,:;=/-' )
	[ -n "$src" ] && echo "PODKOP_SRC=$src"
	[ -x "$EXE_DIR/podkop-srv.sh" ] && echo "PODKOP_SRV=$( "$EXE_DIR/podkop-srv.sh" status 2>/dev/null | grep -E '^(active|servers|packets)[|]' | tr '\n' ';' | tr -cd 'A-Za-z0-9|;._-' )"
fi

c=$( "$EXE_DIR/chgcheck.sh" status 2>/dev/null | head -n 1 | tr -d ' <>&"' )
[ -n "$c" ] && echo "CHANGE=$c"
echo "SAFE_APPLY=$( "$EXE_DIR/safe-apply.sh" status 2>/dev/null | head -n 1 | sed 's/^state: //' )"
exit 0
