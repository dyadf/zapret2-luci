#!/bin/sh

EXE_DIR=$(cd "$(dirname "$0")" 2>/dev/null || exit 1; pwd)
[ -f "$EXE_DIR/comfunc.sh" ] || { echo "ERROR: file $EXE_DIR/comfunc.sh not found!"; exit 1; }
. $EXE_DIR/comfunc.sh

TG_ON=/etc/zapret2-luci/tg.on
TG_DOM=/etc/zapret2-luci/tg.domain
TG_LIST=/etc/zapret2-luci/tg.list
TG_UC=/usr/share/zapret2-luci/tgws.uc
TG_PID=/tmp/zapret2.d/tg.pid
TG_HASH=/tmp/zapret2.d/tg.sha256
TG_PENDING=/tmp/zapret2.d/tg.upgrade
TG_BUILD=/tmp/zapret2.d/tg.build
TG_GRACE=600
TG_STAT=/tmp/zapret2.d/tg.stat
TG_EVENTS=$TG_STAT.events
TG_ARGS=/tmp/zapret2.d/tg.args
TG_UP=/tmp/zapret2.d/tg.up
TG_CHK=/tmp/zapret2.d/tg.chk
TG_LOCK=/tmp/zapret2.d/tg.lock
TG_T=zapret2_luci_tg
# Podkop marks packets at -150 and handles them at -100. Leave them to its proxy.
TG_TP_PRIO=-149
TG_SKIP=
[ ! -f "${PK_PODKOP:-/etc/config/podkop}" ] || TG_SKIP='meta mark and 0x00100000 != 0 return'
TG_NFT_SIG=/tmp/zapret2.d/tg.nft.sig
TG_URL=https://raw.githubusercontent.com/Flowseal/tg-ws-proxy/HEAD/.github/cfproxy-domains.txt
TG_UPORT=80
TG_FIXIP=
TG_LIST_AGE=86400
TG_UP_AGE=21600
TG_MAXUP=4
TG_NETS="149.154.160.0/20, 91.108.4.0/22, 91.108.8.0/22, 91.108.12.0/22, 91.108.16.0/22, 91.108.20.0/22, 91.108.56.0/22, 91.105.192.0/23, 95.161.64.0/20, 185.76.151.0/24"
TG_LISTEN="L18481=1 L18482=2 L18483=3 L18484=4 L18485=5 L18486=203 H18480=0 H18491=1 H18492=2 H18493=3 H18494=4 H18495=5 U18700-18707 U18710-18717=1 U18720-18727=2 U18730-18737=3 U18740-18747=4 U18750-18757=5 L18487=0"
TG_POOL=/tmp/zapret2.d/tg.pool
TG_SITES=/etc/zapret2-luci/tg.sites
TG_AUTO=/etc/zapret2-luci/tg.sites.auto
TG_WEB='contest.com graph.org quiz.directory stel.com t.me telegra.ph telegram.dog telegram.me telegram.org telesco.pe tg.dev'
TG_SDROP=zapret2-luci-tgsites.conf
TG_DNSVER=
TG_CONFDIR=
TG_DNSCALLS=
TG_WK=/etc/zapret2-luci/tg.worker
TG_WKEY=/etc/zapret2-luci/tg.wkey
TG_ROUTER_KEY=/etc/zapret2-luci/tg.routerkey
TG_OLDHOSTS=/etc/zapret2-luci/tg.oldhosts
TG_PREVKEY=/etc/zapret2-luci/tg.prevkey
TG_KEYMODE=/etc/zapret2-luci/tg.keymode
TG_WKRUN=/tmp/zapret2.d/tg.wk
TG_WKJS=/usr/share/zapret2-luci/tg-worker.js
TG_LEARNED=/etc/zapret2-luci/tg.learned
TG_POOL0=18700
TG_POOLN=8
TG_LEARN_AGE=2592000
[ -f /etc/zapret2-luci/tg.test ] && . /etc/zapret2-luci/tg.test

tg_now() { date +%s; }
tg_sock() { [ -f "$TG_UC" ] && ucode -l socket -e 'exit(0)' >/dev/null 2>&1; }
tg_alive()
{
	local p
	p=$( cat $TG_PID 2>/dev/null )
	case "$p" in ''|*[!0-9]*) return 1 ;; esac
	kill -0 "$p" 2>/dev/null && grep -q 'tgws.uc' /proc/$p/cmdline 2>/dev/null
}
tg_valid() { [ "${#1}" -le 230 ] && [ "$(printf %s "$1" | tr -cd 'a-z0-9.-')" = "$1" ] && echo "$1" | grep -qE '^[a-z0-9]([a-z0-9-]{0,62}\.)+[a-z]{2,24}$'; }

tg_wkey()
{
	local k
	k=$( cat $TG_WKEY 2>/dev/null )
	if ! echo "$k" | grep -qE '^[A-Za-z0-9]{16,64}$'; then
		mkdir -p /etc/zapret2-luci
		k=$( head -c 32 /dev/urandom | md5sum | cut -c1-24 )
		( umask 077; echo "$k" > $TG_WKEY )
	fi
	echo "$k"
}

TG_TLS=/tmp/zapret2.d/tg.tls
TG_PREF=/etc/zapret2-luci/tg.prefer
TG_HIST=/tmp/zapret2.d/tg.history
TG_MONTH=/tmp/zapret2.d/tg.month
TG_SAVED=/etc/zapret2-luci/tg.usage
TG_LIMIT=/etc/zapret2-luci/tg.limit

# Counters are local estimates. Keep samples off flash and handle relay restarts.
tg_sample()
{
	local month pid now saved
	[ -s $TG_STAT ] || return 0
	pid=$(cat $TG_PID 2>/dev/null) || return 0
	month=$(date +%Y%m)
	if [ ! -f "$TG_MONTH" ]; then
		awk -v m="$month" '$1==m && $2 ~ /^[0-9]+$/ {print m,$2,0,0; exit}' "$TG_SAVED" 2>/dev/null > "$TG_MONTH" || :
	fi
	awk -v m="$month" -v pid="$pid" '
	FILENAME == ARGV[1] {if ($1 == m) sum=$2; if ($3 == pid) prev=$4; next}
	FNR==1 {delta=$6+$7-prev; if (delta<0) delta=$6+$7; printf "%s %.0f %s %.0f\n",m,sum+delta,pid,$6+$7}
	' $TG_MONTH $TG_STAT > $TG_MONTH.new && [ -s $TG_MONTH.new ] && mv $TG_MONTH.new $TG_MONTH
	# Only aggregate bytes and the checkpoint time go to flash, never peer names.
	now=$(tg_now)
	saved=$(awk '$3 ~ /^[0-9]+$/ {print $3; exit}' "$TG_SAVED" 2>/dev/null)
	if [ "$now" -ge 1704067200 ] && { [ "$now" -lt "${saved:-0}" ] || [ $((now-${saved:-0})) -ge 21600 ]; }; then
		(umask 077
			awk -v now="$now" 'NF==4 {print $1,$2,now}' "$TG_MONTH" > "$TG_SAVED.new" &&
			[ -s "$TG_SAVED.new" ] && mv "$TG_SAVED.new" "$TG_SAVED"
		) || :
	fi
	awk 'NR==1 {t=$1; up=$6; down=$7} $1=="quality" && $13==1 {ms=$5; rate=$7} END {if(t) print t "|" up "|" down "|" ms+0 "|" rate+0}' $TG_STAT >> $TG_HIST
	awk -F'|' -v now="$(tg_now)" '$1>now-86400 && $1<=now {bucket=int($1/60); if(last && bucket!=last) print row; last=bucket; row=$0} END {if(row) print row}' $TG_HIST | tail -n 1440 > $TG_HIST.new && mv $TG_HIST.new $TG_HIST
}

tg_resources()
{
	local pid name
	for name in tg tg.tls; do
		pid=$(cat "/tmp/zapret2.d/$name.pid" 2>/dev/null) || continue
		case "$pid" in ''|*[!0-9]*) continue;; esac
		[ -r "/proc/$pid/status" ] || continue
		awk -v n="$name" '/^VmRSS:/ {mem=$2} FILENAME==ARGV[2] {print "resource|" n "|" mem+0 "|" $14+$15}' "/proc/$pid/status" "/proc/$pid/stat" 2>/dev/null
	done
}


# Keep both r192 path keys and r212 per-host keys available until each server accepts
# the shared router key.
TG_LEGACY=/etc/zapret2-luci/tg.r192
tg_migrate()
{
	local h old legacy
	[ -f "$TG_WKEY" ] && chmod 600 "$TG_WKEY"
	[ ! -e "$TG_KEYMODE" ] || return 0
	mkdir -p /etc/zapret2-luci
	old="$TG_OLDHOSTS.$$"; legacy="$TG_LEGACY.$$"
	(
		umask 077
		: > "$old"; : > "$legacy"
		[ ! -f "$TG_OLDHOSTS" ] || cat "$TG_OLDHOSTS" >> "$old"
		[ ! -f "$TG_LEGACY" ] || cat "$TG_LEGACY" >> "$legacy"
		if [ -s "$TG_WK" ]; then
			tg_wk_hosts | while read -r h; do
				if [ -s "/etc/zapret2-luci/tg.epoch.$h" ]; then
					echo "$h" >> "$old"
				elif [ -s "$TG_WKEY" ]; then
					echo "$h" >> "$legacy"
				fi
			done
		fi
		if sort -u "$old" > "$old.sorted" && [ -s "$old.sorted" ]; then mv "$old.sorted" "$TG_OLDHOSTS"; else rm -f "$old.sorted" "$TG_OLDHOSTS"; fi
		if sort -u "$legacy" > "$legacy.sorted" && [ -s "$legacy.sorted" ]; then mv "$legacy.sorted" "$TG_LEGACY"; else rm -f "$legacy.sorted" "$TG_LEGACY"; fi
		rm -f "$old" "$legacy"
		echo router-key-v1 > "$TG_KEYMODE.$$" && mv "$TG_KEYMODE.$$" "$TG_KEYMODE"
	)
}

tg_retire()
{
	local file
	for file in "$TG_LEGACY" "$TG_OLDHOSTS"; do
		[ -s "$file" ] || continue
		if awk -v h="$1" '$0!=h' "$file" > "$file.$$" && [ -s "$file.$$" ]; then
			mv "$file.$$" "$file"
		else
			rm -f "$file.$$" "$file"
		fi
	done
	rm -f "/etc/zapret2-luci/tg.epoch.$1"
	[ -s "$TG_OLDHOSTS" ] || rm -f "$TG_OLDHOSTS" "$TG_PREVKEY"
	if [ ! -s "$TG_LEGACY" ]; then
		rm -f "$TG_LEGACY"
		[ "$TG_FIXIP" = 127.0.0.1 ] || rm -f "$TG_WKEY"
	fi
}

tg_connect_key()
{
	local h="$1" k ip old legacy=0 oldhost=0
	tg_migrate || return 1
	k=$(tg_key_for "$h") || return 1
	[ "$TG_FIXIP" = 127.0.0.1 ] && legacy=0 || { [ -s "$TG_LEGACY" ] && grep -Fxq "$h" "$TG_LEGACY" && legacy=1; }
	[ "$TG_FIXIP" = 127.0.0.1 ] || { [ -s "$TG_OLDHOSTS" ] && grep -Fxq "$h" "$TG_OLDHOSTS" && oldhost=1; }
	if [ "$legacy" = 1 ] || [ "$oldhost" = 1 ]; then
		if ip=$(tg_wk_probe "$h" "$k"); then
			tg_retire "$h"
			echo "$k $ip"
			return
		fi
		if [ "$oldhost" = 1 ]; then
			old=$(cat "/etc/zapret2-luci/tg.epoch.$h" 2>/dev/null)
			if [ "$(printf %s "$old" | tr -cd 'a-f0-9')" = "$old" ] && [ "${#old}" = 64 ] && [ "$old" != "$k" ] && ip=$(tg_wk_probe "$h" "$old"); then
				echo "$old $ip"
				return
			fi
			old=$(cat "$TG_PREVKEY" 2>/dev/null)
			if [ "$(printf %s "$old" | tr -cd 'a-f0-9')" = "$old" ] && [ "${#old}" = 64 ] && [ "$old" != "$k" ] && ip=$(tg_wk_probe "$h" "$old"); then
				echo "$old $ip"
				return
			fi
		fi
		if [ "$legacy" = 1 ]; then
			old=$(cat "$TG_WKEY") || return 1
			[ "$(printf %s "$old" | tr -cd 'A-Za-z0-9')" = "$old" ] && [ "${#old}" -ge 16 ] && [ "${#old}" -le 64 ] || return 1
			# The r192 Worker requires a path. Keep it off argv and refuse redirects.
			ip=$(printf 'url = "https://%s/%s"\n' "$h" "$old" | curl -q -fsS -m 6 -K - -w '\n%{remote_ip}' 2>/dev/null) || return 1
			[ "$(echo "$ip" | head -n 1)" = ok ] || return 1
			echo "!$old $(echo "$ip" | tail -n 1) $h"
			return
		fi
		return 1
	fi
	ip=$(tg_recent_payload "$h") || ip=$(tg_wk_probe "$h" "$k") || return 1
	echo "$k $ip"
}

tg_key_for()
{
	if [ "$TG_FIXIP" = 127.0.0.1 ]; then tg_wkey; return; fi
	tg_migrate || return 1
	local file="$TG_ROUTER_KEY"
	mkdir -p /etc/zapret2-luci
	if [ ! -s "$file" ]; then
		(umask 077; set -C; head -c 32 /dev/urandom | sha256sum | cut -d' ' -f1 > "$file") 2>/dev/null
	fi
	[ ! -f "$file" ] || chmod 600 "$file"
	grep -Ex '[a-f0-9]{64}' "$file"
}

tg_rotate_key()
{
	local hosts keyfile=$TG_ROUTER_KEY
	tg_migrate || return 1
	if [ "$TG_FIXIP" = 127.0.0.1 ]; then keyfile=$TG_WKEY; fi
	[ -s "$keyfile" ] || tg_key_for >/dev/null || return 1
	[ -s "$TG_WK" ] || { echo "ERROR: no saved servers"; return 1; }
	if [ -s "$TG_PREVKEY" ]; then
		echo "ERROR: finish updating the saved servers before rotating the key again"; return 1
	fi
	(umask 077
		cp "$keyfile" "$TG_PREVKEY.new" && mv "$TG_PREVKEY.new" "$TG_PREVKEY" || exit 1
		hosts=$(tg_wk_hosts)
		printf '%s\n' "$hosts" | sort -u > "$TG_OLDHOSTS.new" && mv "$TG_OLDHOSTS.new" "$TG_OLDHOSTS" || exit 1
		head -c 32 /dev/urandom | sha256sum | cut -d' ' -f1 > "$keyfile.new" &&
		chmod 600 "$keyfile.new" && mv "$keyfile.new" "$keyfile"
	)
}

tg_tls_alive()
{
	local pid
	pid=$(cat $TG_TLS.pid 2>/dev/null)
	case "$pid" in ''|*[!0-9]*) return 1;; esac
	grep -Fq "$TG_TLS.conf" /proc/$pid/cmdline 2>/dev/null
}

tg_tls_stop()
{
	if tg_tls_alive; then
		kill "$(cat $TG_TLS.pid)" 2>/dev/null
		sleep 1
	fi
	rm -f $TG_TLS.pid $TG_TLS.conf
}

tg_tls_start()
{
	local h ip key hh
	[ "$TG_FIXIP" = 127.0.0.1 ] && return 0
	command -v stunnel >/dev/null || return 1
	{
		printf 'pid = %s.pid\nclient = yes\nverifyChain = yes\nCAfile = /etc/ssl/certs/ca-certificates.crt\nTIMEOUTclose = 0\n' "$TG_TLS"
		while read -r h ip key hh; do
			printf '[%s]\naccept = %s:18843\nconnect = %s:443\nsni = %s\ncheckHost = %s\ndelay = yes\n' "$h" "$ip" "$h" "$h" "$h"
		done < $TG_WKRUN
	} > $TG_TLS.new
	if tg_tls_alive && [ "$(cat $TG_TLS.new)" = "$(cat $TG_TLS.conf)" ]; then rm -f $TG_TLS.new; return 0; fi
	tg_tls_stop
	mv $TG_TLS.new $TG_TLS.conf
	stunnel $TG_TLS.conf >/dev/null 2>&1 || return 1
	sleep 1
	tg_tls_alive
}

tg_wk_probe()
{
	local out body ip hh url
	[ -n "$2" ] || return 1
	url=https://$1/relay
	[ "$TG_FIXIP" = 127.0.0.1 ] && url=http://127.0.0.1:$TG_UPORT/relay
	for hh in "$1" "$1."; do
		out=$( printf 'Authorization: Bearer %s\n' "$2" | curl -q -s -m 6 -H @- -H "Host: $hh" -w '\n%{remote_ip}' "$url" 2>/dev/null ) || continue
		body=$( echo "$out" | head -n 1 ); ip=$( echo "$out" | tail -n 1 )
		[ "$body" = ok ] && [ -n "$ip" ] && { echo "$ip $hh"; return 0; }
	done
	return 1
}

tg_wk_hosts() { [ -s $TG_WK ] && tr ', ' '\n\n' < $TG_WK | grep -v '^$' | head -n 16 | while read -r h; do tg_valid "$h" && echo "$h"; done; }

# An active, recently delivering relay needs no separate HTTPS poll.
tg_recent_payload()
{
	[ "$TG_FIXIP" != 127.0.0.1 ] && [ -s "$TG_WKRUN" ] && [ -s "$TG_STAT" ] && tg_alive || return 1
	awk -v host="$1" -v now="$(tg_now)" 'NR==1 {fresh=now-$1>=0 && now-$1<30}
	$1=="quality" && $2==host && $12==1 && $14>0 && now>=$14 && now-$14<90 {live=1}
	END {exit !(fresh && live)}' "$TG_STAT" || return 1
	awk -v h="$1" '$1==h {print $2, $4; found=1} END {exit !found}' "$TG_WKRUN"
}

tg_wk_run()
{
	local h ip k n=0 new=/tmp/zapret2.d/tg.wk.new
	( umask 077; : > $new )
	for h in $( tg_wk_hosts ); do
		ip=$(tg_connect_key "$h") || continue
		n=$((n+1))
		k=${ip%% *}; ip=${ip#* }
		[ "$TG_FIXIP" = 127.0.0.1 ] || ip="127.77.0.$n ${ip#* }"
		echo "$h ${ip% *} $k ${ip#* }" >> $new
	done
	if [ ! -s $new ]; then rm -f $new $TG_WKRUN; return 1; fi
	if [ -s $TG_WKRUN ] && [ "$(cat $TG_WKRUN)" = "$(cat $new)" ]; then rm -f $new; return 0; fi
	mv -f $new $TG_WKRUN
}

tg_decode()
{
	awk '
	BEGIN { lo = "abcdefghijklmnopqrstuvwxyz"; up = "ABCDEFGHIJKLMNOPQRSTUVWXYZ" }
	{
		sub(/\r$/, ""); gsub(/^[ \t]+|[ \t]+$/, "")
		if ($0 == "" || $0 ~ /^#/) next
		if ($0 !~ /\.com$/) { print tolower($0); next }
		p = substr($0, 1, length($0) - 4); n = 0
		for (i = 1; i <= length(p); i++) if (substr(p, i, 1) ~ /[A-Za-z]/) n++
		out = ""
		for (i = 1; i <= length(p); i++) {
			c = substr(p, i, 1)
			k = index(lo, c)
			if (k) { out = out substr(lo, ((k - 1 - n) % 26 + 26) % 26 + 1, 1); continue }
			k = index(up, c)
			if (k) { out = out substr(up, ((k - 1 - n) % 26 + 26) % 26 + 1, 1); continue }
			out = out c
		}
		print tolower(out) ".co.uk"
	}'
}

tg_fetch()
{
	local t=/tmp/zapret2.d/tg.list.new d n=0
	curl -fsS -m 15 -o $t.raw "$TG_URL" 2>/dev/null || { rm -f $t.raw; return 1; }
	echo "#$( tg_now )" > $t
	head -c 8192 $t.raw | tg_decode | head -n 64 | while read -r d; do tg_valid "$d" && echo "$d"; done >> $t
	rm -f $t.raw
	n=$( grep -vc '^#' $t )
	[ "$n" -ge 1 ] || { rm -f $t; return 1; }
	mv -f $t $TG_LIST
	return 0
}

tg_list_fresh()
{
	local s
	s=$( sed -n '1s/^#//p' $TG_LIST 2>/dev/null )
	case "$s" in ''|*[!0-9]*) return 1 ;; esac
	[ $(( $( tg_now ) - s )) -lt $TG_LIST_AGE ]
}

tg_own() { [ -s $TG_DOM ] && tr ', ' '\n\n' < $TG_DOM | grep -v '^$' | while read -r d; do tg_valid "$d" && echo "$d"; done; }

tg_domains()
{
	local own
	own=$( tg_own )
	if [ -n "$own" ]; then echo "$own"; return 0; fi
	tg_list_fresh || tg_fetch
	grep -v '^#' $TG_LIST 2>/dev/null
}

tg_probe()
{
	local out code ip
	out=$( curl -4 -s -m 3 -o /dev/null ${TG_FIXIP:+--resolve "kws2.$1:$TG_UPORT:$TG_FIXIP"} -w '%{http_code} %{remote_ip}' \
		-H 'Connection: Upgrade' -H 'Upgrade: websocket' -H 'Sec-WebSocket-Version: 13' \
		-H 'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==' -H 'Sec-WebSocket-Protocol: binary' \
		"http://kws2.$1:$TG_UPORT/apiws" 2>/dev/null )
	code=${out%% *}; ip=${out#* }
	echo "$ip" | grep -qE '^[0-9]+(\.[0-9]+){3}$' || ip=
	echo "${code:-000} $ip"
	[ "$code" = 101 ] && [ -n "$ip" ]
}

tg_up_build()
{
	local d r n=0
	: > $TG_UP.new; : > $TG_CHK.new
	for d in $( tg_domains ); do
		r=$( tg_probe "$d" )
		if [ $? = 0 ]; then
			echo "$d ${r#* }" >> $TG_UP.new
			echo "chk|$d|ok|${r#* }" >> $TG_CHK.new
			n=$((n + 1))
			[ $n -ge $TG_MAXUP ] && break
		else
			echo "chk|$d|fail|${r%% *}" >> $TG_CHK.new
		fi
	done
	mv -f $TG_CHK.new $TG_CHK
	if [ $n = 0 ]; then rm -f $TG_UP.new; return 1; fi
	mv -f $TG_UP.new $TG_UP
	return 0
}

tg_up_fresh()
{
	local m
	[ -s $TG_UP ] || { [ -f $TG_UP ] && [ -s $TG_WKRUN ]; } || return 1
	m=$( date -r $TG_UP +%s 2>/dev/null )
	case "$m" in ''|*[!0-9]*) return 1 ;; esac
	[ $(( $( tg_now ) - m )) -lt $TG_UP_AGE ] || return 1
	if [ -s $TG_UP ] && [ -s $TG_STAT ] && ! grep -q '^up [^ ]* [0-9]* 0$' $TG_STAT; then return 1; fi
	return 0
}

tg_calls_gone()
{
	local p
	p=$( cat /tmp/zapret2.d/tgudp.pid 2>/dev/null )
	case "$p" in ''|*[!0-9]*) ;; *) grep -q 'tg[a-z]*\.uc' /proc/$p/cmdline 2>/dev/null && kill "$p" 2>/dev/null ;; esac
	# The current Worker also uses table 251. Keep its active TPROXY route.
	if [ "$1" != keep ]; then
		while ip rule del fwmark 0x10000000/0x10000000 lookup 251 2>/dev/null; do :; done
		ip route flush table 251 2>/dev/null
	fi
	rm -f /etc/zapret2-luci/tg.calls /tmp/zapret2.d/tgudp.pid /tmp/zapret2.d/tgudp.stat /tmp/zapret2.d/tgudp.args /tmp/zapret2.d/tg.turn /tmp/zapret2.d/tg.turnerr /tmp/zapret2.d/tg.tpno /tmp/zapret2.d/tg.tperr
	return 0
}
tg_want_exact() { [ -s $TG_WKRUN ] && [ ! -f /tmp/zapret2.d/tg.noexact ]; }
tg_rule() { ip rule list 2>/dev/null | grep -q 'fwmark 0x10000000/0x10000000 lookup 251'; }
tg_nft_ok()
{
	[ "$(cat "$TG_NFT_SIG" 2>/dev/null)" = "$TG_TP_PRIO:$TG_SKIP" ] || return 1
	nft list chain inet $TG_T luci_tgq >/dev/null 2>&1 || return 1
	if tg_want_exact; then nft list chain inet $TG_T luci_tgtp >/dev/null 2>&1 && tg_rule; else ! nft list chain inet $TG_T luci_tgtp >/dev/null 2>&1; fi
}
tg_nft_down()
{
	rm -f "$TG_NFT_SIG"
	nft delete table inet $TG_T 2>/dev/null
	while ip rule del fwmark 0x10000000/0x10000000 lookup 251 2>/dev/null; do :; done
	ip route flush table 251 2>/dev/null
	return 0
}
tg_dcport() { case "$1" in 1|2|3|4|5) echo $(( 18480 + $1 )) ;; 203) echo 18486 ;; esac; }
tg_hint()
{
	echo "$1" | awk -F. '{
		h = 0
		if ($1 == 149 && $2 == 154) {
			if ($3 >= 160 && $3 <= 163) h = 2; else if ($3 >= 164 && $3 <= 166) h = 4; else if ($3 == 167) h = 2
			else if ($3 == 171) h = 5; else if ($3 == 175) h = ($4 < 100) ? 1 : 3
		} else if ($1 == 91 && $2 == 108 && $3 >= 56 && $3 <= 59) h = 5
		print h }'
}
tg_ip() { echo "$1" | grep -qE '^[0-9]{1,3}(\.[0-9]{1,3}){3}$'; }
tg_tgl()
{
	local ip a b now
	now=$( tg_now )
	if [ -s $TG_LEARNED ]; then
		awk -v N="$now" -v A=$TG_LEARN_AGE 'N - $3 < A' $TG_LEARNED > $TG_LEARNED.new 2>/dev/null && mv -f $TG_LEARNED.new $TG_LEARNED
		while read -r ip a b; do tg_ip "$ip" && [ -n "$( tg_dcport "$a" )" ] && nft add element inet $TG_T tgl "{ $ip : $( tg_dcport "$a" ) }" 2>/dev/null; done < $TG_LEARNED
	fi
	[ -s $TG_POOL ] && while read -r ip a b; do tg_ip "$ip" && [ -z "$b" ] && nft add element inet $TG_T tgl "{ $ip : $a }" 2>/dev/null; done < $TG_POOL
	return 0
}

tg_learn()
{
	local port dc ip n h
	tg_nft_ok && tg_alive || return 0
	[ -s $TG_STAT ] && [ -s $TG_POOL ] && awk '$1 == "learn" { print $2, $3 }' $TG_STAT | while read -r port dc; do
		ip=$( awk -v P="$port" '$2 == P && $3 == "" { print $1 }' $TG_POOL )
		tg_ip "$ip" && [ -n "$( tg_dcport "$dc" )" ] || continue
		mkdir -p /etc/zapret2-luci
		grep -q "^$ip " $TG_LEARNED 2>/dev/null || echo "$ip $dc $( tg_now )" >> $TG_LEARNED
		nft delete element inet $TG_T tgl "{ $ip }" 2>/dev/null
		nft add element inet $TG_T tgl "{ $ip : $( tg_dcport "$dc" ) }" 2>/dev/null
		sed -i "s/^$ip $port$/$ip $port done/" $TG_POOL
		zap_log "Telegram: the address $ip is of data center $dc (learned from the answers of Telegram)"
	done
	nft list set inet $TG_T tgunk 2>/dev/null | tr ',{' '\n\n' | sed -n -E 's/^[^0-9]*([0-9]+(\.[0-9]+){3}).*/\1/p' | while read -r ip; do
		grep -q "^$ip " $TG_LEARNED 2>/dev/null && continue
		grep -q "^$ip " $TG_POOL 2>/dev/null && continue
		h=$( tg_hint "$ip" )
		n=$( awk -v L=$(( TG_POOL0 + h * 10 )) '$2 >= L && $2 < L + 10 { n++ } END { print n + 0 }' $TG_POOL 2>/dev/null ); n=${n:-0}
		[ "$n" -lt $TG_POOLN ] || continue
		echo "$ip $(( TG_POOL0 + h * 10 + n ))" >> $TG_POOL
		nft add element inet $TG_T tgl "{ $ip : $(( TG_POOL0 + h * 10 + n )) }" 2>/dev/null
	done
	return 0
}
# Replace only the hooks on upgrades, keeping the live DNS and learned DC sets.
tg_nft_hooks()
{
	local old_tp=
	nft list chain inet $TG_T luci_tgq >/dev/null 2>&1 || return 1
	if nft list chain inet $TG_T luci_tgtp >/dev/null 2>&1; then
		old_tp="delete chain inet $TG_T luci_tgtp"
	fi
	nft -f - <<-EOF
	delete chain inet $TG_T luci_tgnat
	$old_tp
	table inet $TG_T {
		$1
	}
	EOF
}

tg_nft_up()
{
	local ex=0 web_ex= tp= hooks jt="ip daddr @tg4 tcp dport { 80, 443, 5222 } counter jump luci_tgdc"
	if tg_want_exact; then
		ex=1; jt=; web_ex='ip daddr != @tg4'
		tp="chain luci_tgtp {
			type filter hook prerouting priority $TG_TP_PRIO; policy accept;
			$TG_SKIP
			ip daddr @tg4 tcp dport { 80, 443, 5222 } counter meta mark set meta mark or 0x10000000 tproxy ip to 127.0.0.1:18488 accept
		}"
	fi
	hooks="chain luci_tgnat {
		type nat hook prerouting priority -110; policy accept;
		$TG_SKIP
		$jt
		ip daddr @wks4 ip daddr != 198.18.0.0/15 $web_ex tcp dport 443 counter redirect to :18487
	}
	$tp"
	tg_nft_hooks "$hooks" || nft -f - <<-EOF
	table inet $TG_T
	delete table inet $TG_T
	table inet $TG_T {
		set tg4 {
			type ipv4_addr
			flags interval
			elements = { $TG_NETS }
		}
		set tgunk {
			type ipv4_addr
			size 256
			timeout 1h
		}
		map tgl {
			type ipv4_addr : inet_service
			size 1024
		}
		chain luci_tgdc {
			meta nfproto ipv4 meta l4proto tcp redirect to :ip daddr map { 149.154.175.50-149.154.175.59 : 18481, 149.154.167.41-149.154.167.51 : 18482, 95.161.76.100 : 18482, 149.154.175.100 : 18483, 149.154.167.91-149.154.167.92 : 18484, 149.154.171.5 : 18485, 91.108.56.100-91.108.56.200 : 18485, 91.105.192.100 : 18486 }
			meta nfproto ipv4 meta l4proto tcp redirect to :ip daddr map @tgl
			update @tgunk { ip daddr } meta nfproto ipv4 meta l4proto tcp redirect to :ip daddr map { 149.154.160.0-149.154.163.255 : 18492, 149.154.164.0-149.154.166.255 : 18494, 149.154.167.0-149.154.167.255 : 18492, 149.154.171.0-149.154.171.255 : 18495, 149.154.175.0-149.154.175.99 : 18491, 149.154.175.101-149.154.175.255 : 18493, 91.108.56.0-91.108.59.255 : 18495 }
			meta nfproto ipv4 meta l4proto tcp redirect to :18480
		}
		set wks4 {
			type ipv4_addr
			flags timeout
			timeout 6h
			size 4096
		}
		$hooks
		chain luci_tgq {
			type filter hook forward priority -5; policy accept;
			ip daddr @wks4 ip daddr != 198.18.0.0/15 udp dport 443 counter reject
		}
	}
	EOF
	[ $? = 0 ] || return 1
	echo "$TG_TP_PRIO:$TG_SKIP" > "$TG_NFT_SIG" || return 1
	if [ $ex = 1 ]; then
		tg_rule || ip rule add fwmark 0x10000000/0x10000000 lookup 251 priority 9951 2>/dev/null
		ip route replace local default dev lo table 251 2>/dev/null
		tg_rule || return 1
	else
		while ip rule del fwmark 0x10000000/0x10000000 lookup 251 2>/dev/null; do :; done
		ip route flush table 251 2>/dev/null
	fi
	return 0
}

tg_stop()
{
	if tg_alive; then tg_sample; kill "$( cat $TG_PID )" 2>/dev/null; fi
	rm -f $TG_PID $TG_ARGS $TG_STAT $TG_HASH $TG_PENDING $TG_BUILD
	[ "$1" = keep ] || rm -f "$TG_POOL"
}

# The statistics file can lag behind a new client. Match established client
# sockets to this process, ignoring its outgoing pool and other listeners.
tg_has_clients()
{
	local pid
	pid=$(cat "$TG_PID") || return 1
	ls -ln /proc/"$pid"/fd/ 2>/dev/null | awk '
		BEGIN {
			for (p=18480; p<=18495; p++) ports[sprintf("%04X", p)]=1
			for (p=18700; p<=18757; p++) ports[sprintf("%04X", p)]=1
			ports["0050"]=ports["01BB"]=ports["1466"]=1
		}
		$NF ~ /^socket:\[[0-9]+\]$/ { owned[substr($NF,9,length($NF)-9)]=1; next }
		$4 == "01" && ($10 in owned) {
			split($2, a, ":")
			if (a[2] in ports) busy=1
		}
		END { exit !busy }
	' - /proc/net/tcp
}

tg_remaining()
{
	local start now
	now=$(tg_now)
	start=$(cat "$TG_PENDING" 2>/dev/null)
	case "$start" in ''|*[!0-9]*|0*|???????????*) echo 0; return ;; esac
	[ "$start" -le "$now" ] || { echo 0; return; }
	echo $((start + TG_GRACE - now))
}

tg_pending()
{
	[ -s "$TG_PENDING" ] || tg_now > "$TG_PENDING"
}

tg_start()
{
	local args="$TG_LISTEN X18488 Lf=$TG_LEARNED P=$TG_UPORT" d ip
	[ -n "$TG_STALL_MS" ] && args="$args S=$TG_STALL_MS"
	if [ -s $TG_WK ] && tg_wk_run && tg_tls_start; then
		args="$args Wf=$TG_WKRUN R=$(sha256sum "$TG_WKRUN" | cut -c1-12)"
		[ "$TG_FIXIP" = 127.0.0.1 ] || args="$args TLS"
		d=$(cat $TG_PREF 2>/dev/null)
		tg_valid "$d" && args="$args Prefer=$d"
	else
		tg_tls_stop
		rm -f $TG_WKRUN
		[ -s $TG_UP ] || return 1
	fi
	while read -r d ip; do [ -n "$ip" ] && args="$args D=$d@$ip"; done < $TG_UP
	if tg_alive && [ "$( sed 's/@[0-9.,]*//g' $TG_ARGS 2>/dev/null )" = "$( echo "$args" | sed 's/@[0-9.,]*//g' )" ]; then
		[ -f "$TG_PENDING" ] || return 0
		tg_pending
		if tg_has_clients && [ "$(tg_remaining)" -gt 0 ]; then return 0; fi
	fi
	tg_stop keep
	echo "$args" > $TG_ARGS
	sha256sum "$TG_UC" > "$TG_HASH" || rm -f "$TG_HASH"
	start-stop-daemon -S -b -m -p $TG_PID -x /usr/bin/ucode -- "$TG_UC" $TG_STAT $args
	sleep 1
	tg_alive || return 1
	cat /www/luci-static/resources/view/zapret2/build-tools.txt > "$TG_BUILD" 2>/dev/null || :
}

tg_site_list() { cat $TG_SITES $TG_AUTO 2>/dev/null | tr 'A-Z' 'a-z' | while read -r d; do tg_valid "$d" && echo "$d"; done | sort -u | head -n 96; }
tg_nftset() { if [ -n "$TG_DNSVER" ]; then echo "$TG_DNSVER"; else dnsmasq --version 2>/dev/null; fi | grep -qiE '(^|[[:space:]])nftset([[:space:]]|$)'; }
tg_dirs() { if [ -n "$TG_CONFDIR" ]; then echo "$TG_CONFDIR"; return 0; fi; sed -n 's/^[[:space:]]*conf-dir=\([^,]*\).*/\1/p' /tmp/etc/dnsmasq.conf.* 2>/dev/null | sort -u; }
tg_dns_restart() { if [ -n "$TG_DNSCALLS" ]; then echo restart >> "$TG_DNSCALLS"; return 0; fi; /etc/init.d/dnsmasq restart >/dev/null 2>&1; }
tg_sites_apply()
{
	local d txt= c=0 l
	l=$( { printf '%s\n' $TG_WEB; tg_site_list; } | sort -u | tr '\n' '/' )
	if [ -f $TG_ON ] && [ -s $TG_WKRUN ] && [ -n "$l" ] && tg_nftset && tg_nft_ok; then txt="nftset=/${l}4#inet#$TG_T#wks4"; fi
	for d in $( tg_dirs ); do
		[ -d "$d" ] || continue
		if [ -n "$txt" ]; then
			[ "$( cat "$d/$TG_SDROP" 2>/dev/null )" = "$txt" ] && continue
			echo "$txt" > "$d/$TG_SDROP"; chmod 644 "$d/$TG_SDROP"; c=1
		elif [ -f "$d/$TG_SDROP" ]; then
			rm -f "$d/$TG_SDROP"; c=1
		fi
	done
	[ $c = 1 ] || return 0
	nft flush set inet $TG_T wks4 2>/dev/null
	tg_dns_restart
	if [ -n "$txt" ]; then zap_log "Telegram: sites through the Worker: $( tg_site_list | tr '\n' ' ' )"; else zap_log "Telegram: no sites go through the Worker"; fi
	return 0
}

tg_off_now()
{
	local was=0
	tg_nft_ok && was=1
	tg_nft_down; tg_stop; tg_tls_stop; rm -f $TG_WKRUN
	tg_sites_apply
	[ $was = 1 ] && zap_log "Telegram: the relay through Cloudflare is stopped"
	return 0
}

tg_apply()
{
	local was=0
	if [ ! -f $TG_ON ]; then tg_off_now; echo "off"; return 0; fi
	if ! tg_sock; then tg_off_now; echo "no ucode socket module"; return 1; fi
	if ! mkdir $TG_LOCK 2>/dev/null; then
		[ -n "$( find $TG_LOCK -maxdepth 0 -mmin +5 2>/dev/null )" ] && rmdir $TG_LOCK 2>/dev/null
		echo "busy"; return 0
	fi
	if [ "$1" = force ] || ! tg_up_fresh; then
		if ! tg_up_build; then
			if [ ! -s $TG_UP ] && [ -s $TG_WK ] && tg_wk_run; then
				: > $TG_UP
			elif [ ! -s $TG_UP ]; then
				tg_nft_ok && zap_log "Telegram: no Cloudflare domain answers, the relay is stopped until one does"
				tg_nft_down; tg_stop; tg_tls_stop; rmdir $TG_LOCK 2>/dev/null
				echo "no domain answers"; return 1
			else
				touch $TG_UP
			fi
		fi
	fi
	tg_nft_ok && tg_alive && was=1
	if ! tg_start; then
		tg_nft_down; rmdir $TG_LOCK 2>/dev/null
		zap_log "Telegram: the relay did not start"
		echo "the relay did not start"; return 1
	fi
	if ! tg_nft_ok; then
		if ! tg_nft_up 2>/tmp/zapret2.d/tg.err && tg_want_exact; then
			zap_log "Telegram: the firewall cannot hand the connections over with their addresses (tproxy): $( head -n 1 /tmp/zapret2.d/tg.err ) - the relay works by ports"
			: > /tmp/zapret2.d/tg.noexact
		fi
		if ! tg_nft_ok && ! tg_nft_up 2>/tmp/zapret2.d/tg.err; then
			tg_stop; tg_tls_stop; rmdir $TG_LOCK 2>/dev/null
			zap_log "Telegram: the firewall table was not accepted: $( head -n 1 /tmp/zapret2.d/tg.err )"
			echo "nft error"; return 1
		fi
		tg_tgl
	fi
	rm -f /tmp/zapret2.d/tg.err
	tg_sites_apply
	[ $was = 0 ] && zap_log "Telegram: the relay through Cloudflare runs ($( awk '{ printf "%s%s", (NR > 1 ? ", " : ""), $1 }' $TG_UP ))"
	rmdir $TG_LOCK 2>/dev/null
	echo "on, $( grep -c . $TG_UP ) domain(s)$( [ -s $TG_WKRUN ] && echo ", $( grep -c . $TG_WKRUN ) Worker(s)" )"
	return 0
}

tg_status()
{
	local s
	echo "state|$( [ -f $TG_ON ] && echo on || echo off )"
	echo "sock|$( tg_sock && echo ok || echo missing )"
	echo "relay|$( tg_alive && echo running || echo stopped )"
	if tg_alive; then
		local remaining=-1
		if [ -f "$TG_PENDING" ]; then
			remaining=$(tg_remaining)
			[ "$remaining" -ge 0 ] || remaining=0
		fi
		echo "runtime|$(cat "$TG_BUILD" 2>/dev/null)|$remaining"
	fi
	if tg_nft_ok; then
		echo "nft|ok|$( nft list chain inet $TG_T luci_tgnat 2>/dev/null | sed -n 's/.*counter packets \([0-9]*\).*/\1/p' | head -n 1 )"
	else
		echo "nft|missing"
	fi
	echo "own|$( tg_own | tr '\n' ',' | sed 's/,$//' )"
	echo "mode|$( nft list chain inet $TG_T luci_tgtp >/dev/null 2>&1 && echo exact || echo ports )"
	tg_resources
	usage=$TG_MONTH; [ -s "$usage" ] || usage=$TG_SAVED
	echo "month|$(awk -v m="$(date +%Y%m)" '$1==m {print $2}' "$usage" 2>/dev/null)|$(cat $TG_LIMIT 2>/dev/null)"
	echo "prefer|$(cat $TG_PREF 2>/dev/null)"
	[ ! -s "$TG_LEGACY" ] && [ ! -s "$TG_OLDHOSTS" ] || echo "legacy|yes"
	command -v stunnel >/dev/null || echo "tls|missing"
	for s in $( tg_wk_hosts ); do echo "worker|$s|$( cut -d" " -f1 $TG_WKRUN 2>/dev/null | grep -Fxq "$s" && echo ok || echo down )"; done
	s=$( sed -n '1s/^#//p' $TG_LIST 2>/dev/null )
	echo "list|$( awk '!/^#/ { n++ } END { print n + 0 }' $TG_LIST 2>/dev/null )|$s"
	[ -s $TG_UP ] && awk '{ print "up|" $1 "|" $2 }' $TG_UP
	if [ -s $TG_STAT ]; then
		awk -v N="$( tg_now )" 'NR == 1 { printf "stat|%d|%d|%d|%d|%s|%s|%d|%d\n", $2, $3, $4, $5, $6, $7, $8, N - $1 } $1 == "dc" { print "dc|" $2 "|" $3 } $1 == "device" || $1 == "deverr" || $1 == "race" || $1 == "why" || $1 == "hs" || $1 == "tr" || $1 == "raw" || $1 == "pl" || $1 == "cl" || $1 == "quality" || $1 == "rates" || $1 == "timing" || $1 == "health" || $1 == "change" || $1 == "wkcl" || $1 == "big" { gsub(/ /, "|"); print }' $TG_STAT
	fi
	[ -s $TG_SITES ] && sed 's/^/site|/' $TG_SITES
	[ -s $TG_AUTO ] && sed 's/^/autosite|/' $TG_AUTO
	echo "sites|$( if ! tg_nftset; then echo nonftset; elif [ -n "$( for d in $( tg_dirs ); do [ -f "$d/$TG_SDROP" ] && echo y; done )" ]; then echo on; else echo off; fi )|$( nft list set inet $TG_T wks4 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+' | wc -l )|$( nft list chain inet $TG_T luci_tgnat 2>/dev/null | sed -n 's/.*wks4.*counter packets \([0-9]*\).*/\1/p' | head -n 1 )"
	[ -s $TG_LEARNED ] && awk '{ print "learned|" $1 "|" $2 }' $TG_LEARNED
	[ -s $TG_POOL ] && awk '$3 == "" { print "pool|" $1 "|" $2 }' $TG_POOL
	[ -s $TG_CHK ] && cat $TG_CHK
	return 0
}

case "$1" in
	status)
		tg_status
		# A short tail for the existing restricted remote status command.
		[ ! -s "$TG_EVENTS" ] || tail -n 5 "$TG_EVENTS"
		;;
	evidence)
		# Report observed payload separately from a control endpoint check.
		if [ ! -f "$TG_ON" ]; then echo "Telegram Relay: disabled"
		elif ! tg_alive; then echo "Telegram Relay: not running"
		else
			activity=$(awk -v now="$(tg_now)" '
				NR==1 { fresh=now>=$1 && now-$1<30 }
				$1=="payload" && fresh {
					if ($2>0 && now>=$2 && now-$2<90) print "Telegram Relay: app data received within 90 s"
					if ($3>0 && now>=$3 && now-$3<90) print "Telegram Relay: site data received within 90 s"
				}' "$TG_STAT" 2>/dev/null)
			if [ -n "$activity" ]; then
				echo "$activity"
			elif [ -s "$TG_WKRUN" ] && read -r h ip k hh < "$TG_WKRUN" && tg_valid "$h"; then
				if tg_wk_probe "$h" "$k" >/dev/null; then
					echo "Telegram Relay: first Worker endpoint answered, data flow unconfirmed"
				else
					echo "Telegram Relay: first Worker endpoint unconfirmed, no recent data observed"
				fi
			else echo "Telegram Relay: running, no recent data confirmed"; fi
		fi ;;
	errors)
		now=$(tg_now)
		echo "tgclock|$now"
		if [ -s "$TG_EVENTS.minutes" ]; then
			awk -v now="$now" '{age=int(now/60)-$1; if (age>=0 && age<1440) {day+=$2; if (age<60) hour+=$2}}
				END {print "tgcounts|" hour+0 "|" day+0}' "$TG_EVENTS.minutes"
		fi
		[ ! -s "$TG_EVENTS" ] || tail -n 256 "$TG_EVENTS"
		;;
	on)
		mkdir -p /etc/zapret2-luci; : > $TG_ON
		apply_cron_task_skipcache
		tg_apply force
		;;
	off)
		rm -f $TG_ON
		apply_cron_task_skipcache
		tg_apply
		;;
	domain)
		if [ "$2" = "-" ] || [ -z "$2" ]; then
			rm -f $TG_DOM
		else
			for d in $( echo "$2" | tr ',' ' ' ); do tg_valid "$d" || { echo "ERROR: bad domain: $d"; exit 1; }; done
			mkdir -p /etc/zapret2-luci; echo "$2" | tr ',' '\n' | head -n 8 > $TG_DOM
		fi
		rm -f $TG_UP
		[ -f $TG_ON ] && tg_apply force
		;;
	check)
		[ -f $TG_ON ] || { tg_sock || { echo "no ucode socket module"; exit 1; }; tg_up_build; rm -f $TG_UP; tg_status | grep '^chk|'; exit 0; }
		tg_apply force
		tg_status | grep '^chk|'
		;;
	tick)
		[ -f $TG_ON ] || { tg_nft_ok || tg_alive || exit 0; }
		tg_apply; rc=$?
		tg_learn
		tg_sample
		exit $rc
		;;
	upgraded)
		tg_migrate || exit 1
		if [ -f "$TG_ON" ] && tg_alive; then
			if [ ! -s "$TG_HASH" ] || [ "$(sha256sum "$TG_UC")" != "$(cat "$TG_HASH")" ]; then
				tg_pending
			else
				rm -f "$TG_PENDING"
			fi
			if tg_want_exact; then tg_calls_gone keep; else tg_calls_gone; fi
		else
			tg_calls_gone
		fi
		if [ -f "$TG_ON" ]; then tg_apply; else tg_off_now; fi
		exit 0
		;;
	serverkey)
		tg_valid "$2" || exit 1
		tg_key_for "$2"
		;;
	workercode)
		[ -f $TG_WKJS ] || exit 1
		if [ "$TG_FIXIP" = 127.0.0.1 ]; then k=$(tg_wkey)
		else tg_valid "$2" || exit 1; k=$(tg_key_for "$2") || exit 1; fi
		list=$( { printf '%s\n' $TG_WEB; tg_site_list; } | sort -u | tr '\n' ',' | sed 's/,$//' )
		sed "s/__KEY__/$k/;s/__DOMAINS__/$list/" $TG_WKJS
		;;
	prefer)
		if [ "$2" = - ]; then rm -f $TG_PREF
		else tg_wk_hosts | grep -Fxq "$2" || exit 1; echo "$2" > $TG_PREF; fi
		if [ -f $TG_ON ]; then tg_apply; fi
		;;
	rotate)
		tg_rotate_key || exit 1
		rm -f $TG_WKRUN
		tg_stop
		if [ -f $TG_ON ]; then tg_apply; fi
		;;
	limit)
		echo "$2" | grep -Eq '^[0-9]{1,6}$' || exit 1
		mkdir -p /etc/zapret2-luci
		echo "$2" > $TG_LIMIT
		;;
	compare)
		# A single binary frame followed by a close frame, with no upstream connection.
		n=0
		for h in $(tg_wk_hosts); do
			(
			k=$(tg_key_for "$h") || exit 0
			if ! tg_wk_probe "$h" "$k" >/dev/null; then
				if [ -s "$TG_OLDHOSTS" ] && grep -Fxq "$h" "$TG_OLDHOSTS"; then
					old=$(cat "/etc/zapret2-luci/tg.epoch.$h" 2>/dev/null)
					if [ -n "$old" ] && tg_wk_probe "$h" "$old" >/dev/null; then
						k=$old
					elif [ -s "$TG_PREVKEY" ] && tg_wk_probe "$h" "$(cat "$TG_PREVKEY")" >/dev/null; then
						k=$(cat "$TG_PREVKEY")
					fi
				fi
				if [ "$k" = "$(cat "$TG_ROUTER_KEY" 2>/dev/null)" ] && [ -s "$TG_LEGACY" ] && grep -Fxq "$h" "$TG_LEGACY"; then
					old=$(cat "$TG_WKEY" 2>/dev/null)
					ip=$(printf 'url = "https://%s/%s"\n' "$h" "$old" | curl -q -fsS -m 6 -K - -w '\n%{remote_ip}' 2>/dev/null)
					if [ "$(echo "$ip" | head -n 1)" = ok ]; then
						printf '%s|LEGACY|0|0|0|0|0|0\n' "$h"; exit 0
					fi
				fi
			fi
			nonce=$(head -c 32 /dev/urandom | sha256sum | cut -c1-21)A==
			printf 'Authorization: Bearer %s\n' "$k" | curl -q -s --http1.1 -m 5 -H @- \
				-H 'Connection: Upgrade' -H 'Upgrade: websocket' -H 'Sec-WebSocket-Version: 13' \
				-H "Sec-WebSocket-Key: $nonce" -o /dev/null \
				-w "$h|%{http_code}|%{time_namelookup}|%{time_connect}|%{time_appconnect}|%{time_starttransfer}|%{size_download}|%{time_total}\n" \
				"https://$h/relay?probe=1" || :
			) &
			n=$((n+1))
			[ $((n%4)) -ne 0 ] || wait
		done
		wait
		;;
	history)
		awk -F'|' -v now="$(tg_now)" '$1>now-86400 && $1<=now' $TG_HIST 2>/dev/null || :
		;;
	workerkey)
		[ "$TG_FIXIP" = 127.0.0.1 ] && echo "$2" | grep -qE '^[A-Za-z0-9]{16,64}$' || { echo "ERROR: bad key"; exit 1; }
		mkdir -p /etc/zapret2-luci; ( umask 077; echo "$2" > $TG_WKEY )
		rm -f $TG_WKRUN
		;;
	worker)
		previous=$(cat $TG_WK 2>/dev/null)
		if [ "$2" = "-" ] || [ -z "$2" ]; then
			rm -f $TG_WK $TG_WKRUN
		else
			if [ "$TG_FIXIP" != 127.0.0.1 ] && ! command -v stunnel >/dev/null; then echo "ERROR: install stunnel and ca-bundle"; exit 1; fi
			good=; bad=; count=0
			for a in $( echo "$2" | tr 'A-Z,;' 'a-z  ' ); do
				h=$( echo "$a" | sed 's|^[a-z]*://||; s|[/?#].*$||; s|:.*$||' )
				tg_valid "$h" || { echo "ERROR: bad address: $a"; exit 1; }
				case "$good " in *" $h "*) continue;; esac
				count=$((count+1))
				[ "$count" -le 16 ] || { echo "ERROR: maximum 16 servers"; exit 1; }
				if tg_connect_key "$h" >/dev/null; then good="$good $h"; else bad="$bad $h"; fi
			done
			[ -z "$bad" ] || { echo "ERROR: does not answer to the key of this router:$bad (deploy the code of the page as it is)"; exit 1; }
			[ -n "$good" ] || { echo "ERROR: no address"; exit 1; }
			mkdir -p /etc/zapret2-luci; echo $good | tr ' ' '\n' | head -n 16 > $TG_WK
		fi
		rm -f $TG_WKRUN
		if [ -f $TG_ON ]; then
			tg_stop
			if ! tg_apply || { [ -s $TG_WK ] && [ ! -s $TG_WKRUN ]; }; then
				if [ -n "$previous" ]; then echo "$previous" > $TG_WK; else rm -f $TG_WK; fi
				tg_stop; tg_apply >/dev/null
				echo "ERROR: restored previous server list"
				exit 1
			fi
		fi
		for h in $previous; do
			tg_wk_hosts | grep -Fxq "$h" || tg_retire "$h"
		done
		;;
	sites)
		if [ "$2" = "-" ] || [ -z "$2" ]; then
			rm -f $TG_SITES
		else
			: > $TG_SITES.new
			for a in $( echo "$2" | tr 'A-Z,;' 'a-z  ' ); do
				h=$( echo "$a" | sed 's|^[a-z]*://||; s|[/?#].*$||; s|:.*$||; s|^\*\.||; s|^www\.||' )
				tg_valid "$h" || { rm -f $TG_SITES.new; echo "ERROR: bad name: $a"; exit 1; }
				echo "$h" >> $TG_SITES.new
			done
			sort -u $TG_SITES.new | head -n 64 > $TG_SITES.tmp; mv -f $TG_SITES.tmp $TG_SITES.new
			[ -s $TG_SITES.new ] || { rm -f $TG_SITES.new; echo "ERROR: no name"; exit 1; }
			mkdir -p /etc/zapret2-luci; mv -f $TG_SITES.new $TG_SITES
		fi
		tg_sites_apply
		tg_nftset || echo "no nftset in dnsmasq (dnsmasq-full is needed)"
		;;
	auto-add|auto-del)
		h=$( echo "$2" | tr 'A-Z' 'a-z' | sed 's|^www\.||' )
		tg_valid "$h" || { echo "ERROR: bad name"; exit 1; }
		if [ "$1" = auto-add ]; then
			grep -qx "$h" $TG_AUTO 2>/dev/null && exit 0
			grep -qx "$h" $TG_SITES 2>/dev/null && exit 0
			[ "$( grep -c . $TG_AUTO 2>/dev/null || echo 0 )" -lt 32 ] || exit 0
			mkdir -p /etc/zapret2-luci; echo "$h" >> $TG_AUTO
			zap_log "Telegram: $h is blocked by its address and no working address was found - it goes through the Worker"
		else
			grep -qx "$h" $TG_AUTO 2>/dev/null || exit 0
			grep -vx "$h" $TG_AUTO > $TG_AUTO.new; mv -f $TG_AUTO.new $TG_AUTO; [ -s $TG_AUTO ] || rm -f $TG_AUTO
			zap_log "Telegram: $h opens directly again - taken out of the Worker"
		fi
		tg_sites_apply
		;;
	relearn)
		rm -f $TG_LEARNED
		tg_stop; tg_nft_down
		[ -f $TG_ON ] && tg_apply
		;;
	clean)
		tg_nft_down; tg_stop; tg_tls_stop; tg_calls_gone
		for d in $( tg_dirs ); do [ -f "$d/$TG_SDROP" ] && { rm -f "$d/$TG_SDROP"; tg_dns_restart; }; done
		rm -f "$TG_EVENTS" "$TG_EVENTS.new" "$TG_EVENTS.minutes" "$TG_EVENTS.minutes.new" $TG_UP $TG_CHK $TG_WKRUN $TG_HIST $TG_MONTH /tmp/zapret2.d/tg.err; rmdir $TG_LOCK 2>/dev/null
		;;
	*)
		echo "usage: tg.sh status|on|off|domain <name[,name]|->|worker <address[,address]|->|workercode|sites <name[,name]|->|check|relearn|tick"
		exit 1
		;;
esac
