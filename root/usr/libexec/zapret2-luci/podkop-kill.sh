#!/bin/sh

EXE_DIR=$(cd "$(dirname "$0")" 2>/dev/null || exit 1; pwd)
[ -f "$EXE_DIR/comfunc.sh" ] || { echo "ERROR: file $EXE_DIR/comfunc.sh not found!"; exit 1; }
. $EXE_DIR/comfunc.sh

PK_CFG=${PK_PODKOP:-/etc/config/podkop}
PK_UCI=${PK_UCI:-uci}
PK_RAW=${PK_RAW:-https://raw.githubusercontent.com/itdoginfo/allow-domains/main}
PK_MAXAGE=86400
PK_LOCK=/tmp/zapret2.d/pkill.lock
PK_SUM=${PK_SUM:-/tmp/zapret2.d/podkop.sum}
PK_HOLD=zapret2_luci_pkhold

pk_sum() { pk_show | grep -v 'shutdown_correctly' | md5sum | cut -c1-32; }

pk_show() { [ -f "$PK_CFG" ] && $PK_UCI -q show podkop 2>/dev/null; }

pk_sections()
{
	pk_show | awk -F= '
		!/^podkop\.[A-Za-z0-9_]+(\.[A-Za-z0-9_]+)?=/ { next }
		{ k = $1; v = substr($0, length(k) + 2); n = split(k, a, "."); s = a[2]; o = a[3]; gsub(/\047/, "", v) }
		n == 2 && (v == "section" || v == "main") { if (!(s in seen)) { seen[s] = 1; ord[++c] = s } next }
		n == 3 && (o == "connection_type" || o == "mode") { ct[s] = v }
		END { for (i = 1; i <= c; i++) print ord[i] "|" (ct[ord[i]] == "" ? "proxy" : ct[ord[i]]) }'
}

pk_list() { pk_show | sed -n "s/^podkop\.$1\.$2=//p" | grep -o "'[^']*'" | tr -d "'"; }

pk_opt() { pk_show | sed -n "s/^podkop\.$1\.$2='\(.*\)'\$/\1/p" | head -n 1; }

pk_clean()
{
	tr 'A-Z\r' 'a-z\n' | sed 's/[#;].*$//; s#//.*$##' | tr ', \t' '\n\n\n' |
		sed 's/^\*\.//; s/^\.//; s/\.$//' | grep -E '^[a-z0-9_-]+(\.[a-z0-9_-]+)+$'
}

pk_comm_path()
{
	case "$1" in
		russia_inside)  echo Russia/inside-raw.lst ;;
		russia_outside) echo Russia/outside-raw.lst ;;
		ukraine_inside) echo Ukraine/inside-raw.lst ;;
		geoblock|block|porn|news|anime|hodca) echo "Categories/$1.lst" ;;
		youtube|hdrezka|tiktok|google_ai|google_play|google_meet|discord|meta|twitter|cloudflare|cloudfront|digitalocean|hetzner|ovh|telegram|roblox) echo "Services/$1.lst" ;;
	esac
}

pk_fetch()
{
	local url=$1 out=$2 t
	mkdir -p "$PK_DIR"
	if [ -s "$out" ]; then
		t=$( date -r "$out" +%s 2>/dev/null ); t=${t:-0}
		[ $(( $( date +%s ) - t )) -lt $PK_MAXAGE ] && return 0
	fi
	[ -n "$PK_NONET" ] && return 0
	if curl -fsL --max-time 30 $PK_CURL_OPT "$url" -o "$out.new" 2>/dev/null && [ -s "$out.new" ]; then
		mv -f "$out.new" "$out"
	else
		rm -f "$out.new"
		[ -s "$out" ] || echo "$url" >> "$PK_DIR/failed"
	fi
}

pk_remote()
{
	local url=$1 f
	f="$PK_DIR/r.$( echo "$url" | md5sum | cut -c1-16 )"
	pk_fetch "$url" "$f"
	[ -s "$f" ] || return 0
	case "$url" in
		*.srs)
			command -v sing-box >/dev/null 2>&1 || { echo "$url (needs sing-box to read)" >> "$PK_DIR/failed"; return 0; }
			sing-box rule-set decompile "$f" -o "$f.json" >/dev/null 2>&1 || return 0
			{ jsonfilter -i "$f.json" -e '@.rules[*].domain_suffix[*]' 2>/dev/null; jsonfilter -i "$f.json" -e '@.rules[*].domain[*]' 2>/dev/null; }
			rm -f "$f.json" ;;
		*.json)
			{ jsonfilter -i "$f" -e '@.rules[*].domain_suffix[*]' 2>/dev/null; jsonfilter -i "$f" -e '@.rules[*].domain[*]' 2>/dev/null; } ;;
		*) cat "$f" ;;
	esac
}

pk_section_names()
{
	local s=$1 t n p f
	t=$( pk_opt "$s" user_domain_list_type ); [ -n "$t" ] || t=$( pk_opt "$s" custom_domains_list_type )
	case "$t" in
		dynamic) pk_list "$s" user_domains; pk_list "$s" custom_domains ;;
		text) $PK_UCI -q get "podkop.$s.user_domains_text"; $PK_UCI -q get "podkop.$s.custom_domains_text" ;;
	esac
	for n in $( pk_list "$s" community_lists ) $( [ "$( pk_opt "$s" domain_list_enabled )" = 0 ] || pk_list "$s" domain_list ); do
		p=$( pk_comm_path "$n" )
		[ -n "$p" ] || { echo "community list $n (unknown)" >> "$PK_DIR/failed"; continue; }
		f="$PK_DIR/c.$n"
		pk_fetch "$PK_RAW/$p" "$f"
		[ -s "$f" ] && cat "$f"
	done
	for f in $( pk_list "$s" local_domain_lists ) $( pk_list "$s" custom_local_domains ); do
		[ -f "$f" ] && cat "$f"
	done
	for n in $( pk_list "$s" remote_domain_lists ) $( pk_list "$s" custom_download_domains ); do
		case "$n" in http://*|https://*) pk_remote "$n" ;; esac
	done
}

pk_put() { if cmp -s "$1.new" "$1"; then rm -f "$1.new"; else mv -f "$1.new" "$1"; chmod 644 "$1"; fi; }

do_build()
{
	local s ct was now
	mkdir "$PK_LOCK" 2>/dev/null || { echo "a build already runs"; return 0; }
	mkdir -p "$PK_DIR"; rm -f "$PK_DIR/failed"
	was=0; [ -s "$PK_HOSTS" ] && was=1
	: > "$PK_HOSTS.raw"; : > "$PK_EXCL.raw"
	pk_sections | while IFS='|' read -r s ct; do
		case "$ct" in
			exclusion) pk_section_names "$s" >> "$PK_EXCL.raw" ;;
			*) pk_section_names "$s" >> "$PK_HOSTS.raw" ;;
		esac
	done
	pk_clean < "$PK_HOSTS.raw" | sort -u > "$PK_HOSTS.new"
	pk_clean < "$PK_EXCL.raw" | sort -u > "$PK_EXCL.new"
	rm -f "$PK_HOSTS.raw" "$PK_EXCL.raw"
	if [ ! -s "$PK_HOSTS.new" ] && [ -s "$PK_HOSTS" ] && { [ -s "$PK_DIR/failed" ] || [ -z "$( pk_sections )" ]; }; then
		rm -f "$PK_HOSTS.new" "$PK_EXCL.new"
		rmdir "$PK_LOCK" 2>/dev/null
		echo "the settings of Podkop could not be read in full: the list is kept as it was"
		return 0
	fi
	pk_put "$PK_HOSTS"; pk_put "$PK_EXCL"
	rmdir "$PK_LOCK" 2>/dev/null
	now=0; [ -s "$PK_HOSTS" ] && now=1
	echo "names: $( grep -c . "$PK_HOSTS" 2>/dev/null ), not through Podkop: $( grep -c . "$PK_EXCL" 2>/dev/null )"
	[ -s "$PK_DIR/failed" ] && sed 's/^/could not be read: /' "$PK_DIR/failed"
	[ $was != $now ] && return 10
	return 0
}

do_status()
{
	local on=off n
	pk_on && on=on
	[ -f "$PK_CFG" ] || { echo "podkop|none"; return 0; }
	echo "kill|$on"
	echo "names|$( grep -c . "$PK_HOSTS" 2>/dev/null || echo 0 )|$( grep -c . "$PK_EXCL" 2>/dev/null || echo 0 )"
	pk_sections | sed 's/^/section|/'
	[ -s "$PK_DIR/failed" ] && sed 's/^/failed|/' "$PK_DIR/failed"
	if ${PK_PIDOF:-pidof} sing-box >/dev/null 2>&1; then echo "proxy|running"; else echo "proxy|stopped"; fi
	if [ -s "$PK_STAT" ]; then
		head -n 1 "$PK_STAT" | awk '{ print "stopped|" $1 + 0 "|" $2 + 0 }'
		sed 1d "$PK_STAT" | sort -rn | head -n 8 | awk '{ print "name|" $2 "|" $1 }'
	fi
}

case "$1" in
	build)
		do_build; rc=$?
		[ $rc = 10 ] && [ "$2" = apply ] && pk_on && "$EXE_DIR/safe-apply.sh" apply 0 auto >/dev/null 2>&1
		exit 0
		;;
	on|off)
		[ -f "$PK_CFG" ] || { echo "ERROR: Podkop is not installed here"; exit 1; }
		v=0; [ "$1" = on ] && v=1
		uci set $ZAPRET_CFG_SEC.PODKOP_KILL=$v && uci commit $ZAPRET_CFG_NAME || exit 1
		[ $v = 1 ] && do_build
		apply_cron_task_pkill
		"$EXE_DIR/safe-apply.sh" apply 0 auto
		exit $?
		;;
	status)
		do_status
		;;
	hold)
		command -v nft >/dev/null 2>&1 || exit 0
		if [ "$2" = on ]; then
			pk_active || exit 0
			nft -f - <<-EOF || exit 1
			table inet $PK_HOLD
			delete table inet $PK_HOLD
			table inet $PK_HOLD {
				chain luci_pkhold {
					type filter hook forward priority -1; policy accept;
					tcp dport 443 ct state new counter reject with tcp reset
					udp dport 443 counter reject
				}
			}
			EOF
			[ -n "$PK_HOLD_FG" ] || bg_run /tmp/zapret2.d/pkhold.pid "sleep ${PK_HOLD_MAX:-30}; nft delete table inet $PK_HOLD 2>/dev/null" 2>/dev/null
		else
			nft delete table inet $PK_HOLD 2>/dev/null
		fi
		exit 0
		;;
	seed)
		[ -f "$PK_CFG" ] && pk_sum > "$PK_SUM"
		;;
	changed)
		[ -f "$PK_CFG" ] || exit 0
		new=$( pk_sum ); old=$( cat "$PK_SUM" 2>/dev/null )
		echo "$new" > "$PK_SUM"
		[ -n "$old" ] && [ "$old" != "$new" ] || exit 0
		if [ "$( uci -q get $ZAPRET_CFG_SEC.PODKOP_RESTART )" != 0 ] && [ -x "${PK_INITD:-/etc/init.d/podkop}" ]; then
			sleep ${PK_SETTLE:-5}
			if [ "$( cat "$PK_SUM" 2>/dev/null )" = "$new" ] && mkdir /tmp/zapret2.d/podkop.rst 2>/dev/null; then
				zap_log "the settings of Podkop changed: Podkop is restarted so that they take effect"
				"${PK_INITD:-/etc/init.d/podkop}" restart >/dev/null 2>&1
				rmdir /tmp/zapret2.d/podkop.rst 2>/dev/null
			fi
		fi
		if pk_on; then
			do_build >/dev/null 2>&1
			[ $? = 10 ] && "$EXE_DIR/safe-apply.sh" apply 0 auto >/dev/null 2>&1
		fi
		;;
	*)
		echo "usage: podkop-kill.sh status|on|off|build [apply]|seed|changed|hold on|off"; exit 2 ;;
esac
exit 0
