#!/bin/sh

EXE_DIR=$(cd "$(dirname "$0")" 2>/dev/null || exit 1; pwd)
[ -f "$EXE_DIR/comfunc.sh" ] || { echo "ERROR: file $EXE_DIR/comfunc.sh not found!"; exit 1; }
. $EXE_DIR/comfunc.sh

TG_ON=/etc/zapret2-luci/tg.on
TG_DOM=/etc/zapret2-luci/tg.domain
TG_LIST=/etc/zapret2-luci/tg.list
TG_UC=/usr/share/zapret2-luci/tgws.uc
TG_PID=/tmp/zapret2.d/tg.pid
TG_STAT=/tmp/zapret2.d/tg.stat
TG_ARGS=/tmp/zapret2.d/tg.args
TG_UP=/tmp/zapret2.d/tg.up
TG_CHK=/tmp/zapret2.d/tg.chk
TG_LOCK=/tmp/zapret2.d/tg.lock
TG_T=zapret2_luci_tg
TG_URL=https://raw.githubusercontent.com/Flowseal/tg-ws-proxy/HEAD/.github/cfproxy-domains.txt
TG_UPORT=80
TG_FIXIP=
TG_LIST_AGE=86400
TG_UP_AGE=21600
TG_MAXUP=4
TG_NETS="149.154.160.0/20, 91.108.4.0/22, 91.108.8.0/22, 91.108.12.0/22, 91.108.16.0/22, 91.108.20.0/22, 91.108.56.0/22, 91.105.192.0/23, 95.161.64.0/20, 185.76.151.0/24"
TG_LISTEN="L18481=1 L18482=2 L18483=3 L18484=4 L18485=5 L18486=203 H18480=0 H18491=1 H18492=2 H18493=3 H18494=4 H18495=5 U18700-18707 U18710-18717=1 U18720-18727=2 U18730-18737=3 U18740-18747=4 U18750-18757=5"
TG_POOL=/tmp/zapret2.d/tg.pool
TG_WK=/etc/zapret2-luci/tg.worker
TG_WKEY=/etc/zapret2-luci/tg.wkey
TG_WKRUN=/tmp/zapret2.d/tg.wk
TG_WKJS=/usr/share/zapret2-luci/tg-worker.js
TG_CALLS=/etc/zapret2-luci/tg.calls
TG_UUC=/usr/share/zapret2-luci/tgturn.uc
TG_TURN=/tmp/zapret2.d/tg.turn
TG_TURNSRV=turn.cloudflare.com:3478
TG_TURNAGE=43200
TG_CHECKPEERS=91.108.9.37:1400,91.108.9.83:599,91.108.9.8:598
TG_UPID=/tmp/zapret2.d/tgudp.pid
TG_USTAT=/tmp/zapret2.d/tgudp.stat
TG_UARGS=/tmp/zapret2.d/tgudp.args
TG_UDPDEF=
TG_TPM=0x10000000
TG_TPT=251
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
tg_valid() { echo "$1" | grep -qE '^[a-z0-9]([a-z0-9-]{0,62}\.)+[a-z]{2,24}$'; }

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

tg_wk_probe()
{
	local out body ip
	out=$( curl -4 -s -m 6 ${TG_FIXIP:+--resolve "$1:$TG_UPORT:$TG_FIXIP"} -w '\n%{remote_ip}' "http://$1:$TG_UPORT/$2" 2>/dev/null )
	body=$( echo "$out" | head -n 1 ); ip=$( echo "$out" | tail -n 1 )
	[ "$body" = ok ] && tg_ip "$ip" || return 1
	echo "$ip"
}

tg_wk_hosts() { [ -s $TG_WK ] && tr ', ' '\n\n' < $TG_WK | grep -v '^$' | head -n 16 | while read -r h; do tg_valid "$h" && echo "$h"; done; }

tg_wk_run()
{
	local h ip k new=/tmp/zapret2.d/tg.wk.new
	k=$( tg_wkey )
	( umask 077; : > $new )
	for h in $( tg_wk_hosts ); do
		ip=$( tg_wk_probe "$h" "$k" ) || ip=$( tg_wk_probe "$h" "$k" ) || continue
		echo "$h $ip $k" >> $new
	done
	if [ ! -s $new ]; then rm -f $new $TG_WKRUN; return 1; fi
	if [ -s $TG_WKRUN ] && [ "$( cut -d' ' -f1,3 $TG_WKRUN )" = "$( cut -d' ' -f1,3 $new )" ]; then rm -f $new; return 0; fi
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

tg_calls_want() { [ -f $TG_ON ] && [ -f $TG_CALLS ] && [ -s $TG_WKRUN ] && [ -f $TG_UUC ]; }
tg_turn_creds()
{
	local m h k out
	m=$( date -r $TG_TURN +%s 2>/dev/null )
	[ -s $TG_TURN ] && [ "$1" != force ] && [ $(( $( tg_now ) - ${m:-0} )) -lt $TG_TURNAGE ] && return 0
	[ -s $TG_WKRUN ] || return 1
	while read -r h ip k; do
		out=$( curl -s -m 10 ${TG_FIXIP:+--resolve "$h:$TG_UPORT:$TG_FIXIP"} -w '\n%{http_code}' "$( [ -n "$TG_FIXIP" ] && echo http || echo https )://$h${TG_FIXIP:+:$TG_UPORT}/$k/turn" 2>/dev/null )
		if [ "$( echo "$out" | tail -n 1 )" = 200 ] && echo "$out" | head -n 1 | grep -qE '^[A-Za-z0-9+/=:._-]+ [A-Za-z0-9+/=:._-]+$'; then
			( umask 077; echo "$out" | head -n 1 > $TG_TURN )
			rm -f /tmp/zapret2.d/tg.turnerr; return 0
		fi
		echo "$( echo "$out" | tail -n 1 ) $( echo "$out" | head -n 1 | tr -cd 'A-Za-z0-9 ._-' | cut -c1-60 )" > /tmp/zapret2.d/tg.turnerr
	done < $TG_WKRUN
	rm -f $TG_TURN; return 1
}
tg_udp_alive()
{
	local p
	p=$( cat $TG_UPID 2>/dev/null )
	case "$p" in ''|*[!0-9]*) return 1 ;; esac
	kill -0 "$p" 2>/dev/null && grep -q 'tgturn.uc' /proc/$p/cmdline 2>/dev/null
}
tg_tp_has() { nft list chain inet $TG_T luci_tgtp >/dev/null 2>&1; }
tg_tp_down()
{
	if tg_tp_has; then nft flush chain inet $TG_T luci_tgtp 2>/dev/null; nft delete chain inet $TG_T luci_tgtp 2>/dev/null; fi
	while ip rule del fwmark $TG_TPM/$TG_TPM lookup $TG_TPT 2>/dev/null; do :; done
	ip route flush table $TG_TPT 2>/dev/null
	return 0
}
tg_tp_up()
{
	if ! tg_tp_has; then
		printf '%s\n' "table inet $TG_T {" "chain luci_tgtp {" "type filter hook prerouting priority -150; policy accept;" \
			"ip daddr @tg4 meta l4proto udp counter tproxy ip to 127.0.0.1:18790 meta mark set meta mark or $TG_TPM accept" "}" "}" | nft -f - 2>/tmp/zapret2.d/tg.tperr || return 1
	fi
	ip rule list 2>/dev/null | grep -q "lookup $TG_TPT" || ip rule add fwmark $TG_TPM/$TG_TPM lookup $TG_TPT priority 9951 2>/dev/null || return 1
	ip route replace local default dev lo table $TG_TPT 2>/dev/null
}
tg_udp_stop() { if tg_udp_alive; then kill "$( cat $TG_UPID )" 2>/dev/null; fi; rm -f $TG_UPID $TG_UARGS $TG_USTAT; }
tg_udp_apply()
{
	local args
	if ! tg_calls_want; then tg_udp_stop; tg_tp_down; rm -f /tmp/zapret2.d/tg.tpno; return 0; fi
	if ! tg_tp_up; then
		[ -f /tmp/zapret2.d/tg.tpno ] || zap_log "Telegram calls: the firewall cannot hand the packets over (tproxy): $( head -n 1 /tmp/zapret2.d/tg.tperr 2>/dev/null )"
		: > /tmp/zapret2.d/tg.tpno
		tg_udp_stop; tg_tp_down
		return 0
	fi
	rm -f /tmp/zapret2.d/tg.tpno /tmp/zapret2.d/tg.tperr
	if ! tg_turn_creds; then tg_udp_stop; tg_tp_down; return 0; fi
	args="T=$TG_TURNSRV Cf=$TG_TURN${TG_UDPDEF:+ O=$TG_UDPDEF}"
	if tg_udp_alive && [ "$( cat $TG_UARGS 2>/dev/null )" = "$args" ]; then return 0; fi
	tg_udp_stop
	echo "$args" > $TG_UARGS
	start-stop-daemon -S -b -m -p $TG_UPID -x /usr/bin/ucode -- "$TG_UUC" $TG_USTAT $args
}
tg_nft_ok() { nft list chain inet $TG_T luci_tgudp >/dev/null 2>&1; }
tg_nft_down() { nft delete table inet $TG_T 2>/dev/null; return 0; }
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
tg_nft_up()
{
	nft -f - <<-EOF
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
		set tgudp {
			type ipv4_addr . inet_service
			size 128
			timeout 30m
		}
		chain luci_tgudp {
			type filter hook forward priority -5; policy accept;
			ip daddr @tg4 meta l4proto udp counter add @tgudp { ip daddr . udp dport }
			ip saddr @tg4 meta l4proto udp counter
		}
		chain luci_tgnat {
			type nat hook prerouting priority -110; policy accept;
			ip daddr @tg4 tcp dport { 80, 443, 5222 } counter jump luci_tgdc
		}
	}
	EOF
}

tg_stop()
{
	if tg_alive; then kill "$( cat $TG_PID )" 2>/dev/null; fi
	rm -f $TG_PID $TG_ARGS $TG_STAT $TG_POOL
}

tg_start()
{
	local args="$TG_LISTEN P=$TG_UPORT" d ip
	if [ -s $TG_WK ] && tg_wk_run; then args="$args Wf=$TG_WKRUN"; fi
	while read -r d ip; do [ -n "$ip" ] && args="$args D=$d@$ip"; done < $TG_UP
	if tg_alive && [ "$( sed 's/@[0-9.,]*//g' $TG_ARGS 2>/dev/null )" = "$( echo "$args" | sed 's/@[0-9.,]*//g' )" ]; then return 0; fi
	tg_stop
	echo "$args" > $TG_ARGS
	start-stop-daemon -S -b -m -p $TG_PID -x /usr/bin/ucode -- "$TG_UC" $TG_STAT $args
	rm -f $TG_POOL; tg_nft_down
	sleep 1
	tg_alive
}

tg_off_now()
{
	local was=0
	tg_nft_ok && was=1
	tg_tp_down; tg_nft_down; tg_stop; tg_udp_stop; rm -f $TG_WKRUN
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
				tg_nft_down; tg_stop; rmdir $TG_LOCK 2>/dev/null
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
		if ! tg_nft_up 2>/tmp/zapret2.d/tg.err; then
			tg_stop; rmdir $TG_LOCK 2>/dev/null
			zap_log "Telegram: the firewall table was not accepted: $( head -n 1 /tmp/zapret2.d/tg.err )"
			echo "nft error"; return 1
		fi
		tg_tgl
	fi
	rm -f /tmp/zapret2.d/tg.err
	tg_udp_apply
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
	if tg_nft_ok; then
		echo "nft|ok|$( nft list chain inet $TG_T luci_tgnat 2>/dev/null | sed -n 's/.*counter packets \([0-9]*\).*/\1/p' | head -n 1 )"
	else
		echo "nft|missing"
	fi
	echo "own|$( tg_own | tr '\n' ',' | sed 's/,$//' )"
	for s in $( tg_wk_hosts ); do echo "worker|$s|$( grep -q "^$s " $TG_WKRUN 2>/dev/null && echo ok || echo down )"; done
	s=$( sed -n '1s/^#//p' $TG_LIST 2>/dev/null )
	echo "list|$( awk '!/^#/ { n++ } END { print n + 0 }' $TG_LIST 2>/dev/null )|$s"
	[ -s $TG_UP ] && awk '{ print "up|" $1 "|" $2 }' $TG_UP
	if [ -s $TG_STAT ]; then
		awk -v N="$( tg_now )" 'NR == 1 { printf "stat|%d|%d|%d|%d|%d|%d|%d|%d\n", $2, $3, $4, $5, $6, $7, $8, N - $1 } $1 == "dc" { print "dc|" $2 "|" $3 } $1 == "why" || $1 == "hs" || $1 == "tr" || $1 == "raw" { gsub(/ /, "|"); print }' $TG_STAT
	fi
	nft list chain inet $TG_T luci_tgudp 2>/dev/null | awk '/counter packets/ { for (i = 1; i <= NF; i++) if ($i == "packets") n[++k] = $(i + 1) } END { if (k) print "udp|" n[1] + 0 "|" n[2] + 0 }'
	nft list set inet $TG_T tgudp 2>/dev/null | tr ',{' '\n\n' | sed -n -E 's/^[^0-9]*([0-9]+(\.[0-9]+){3}) \. ([0-9]+).*/udpdst|\1|\3/p' | head -n 20
	echo "calls|$( [ -f $TG_CALLS ] && echo on || echo off )|$( if [ -f /tmp/zapret2.d/tg.tpno ]; then echo unavailable; elif tg_udp_alive; then echo running; elif [ -f $TG_CALLS ] && [ -s $TG_WKRUN ] && [ ! -s $TG_TURN ]; then echo noturn; else echo stopped; fi )|$( cat /tmp/zapret2.d/tg.turnerr 2>/dev/null )"
	[ -s $TG_USTAT ] && awk 'NR == 1 { printf "ustat|%d|%d|%d|%d|%d|%d\n", $2, $3, $4, $5, $6, $7 } $1 == "flow" { gsub(/ /, "|"); print "u" $0 }' $TG_USTAT | head -n 24
	[ -s $TG_LEARNED ] && awk '{ print "learned|" $1 "|" $2 }' $TG_LEARNED
	[ -s $TG_POOL ] && awk '$3 == "" { print "pool|" $1 "|" $2 }' $TG_POOL
	[ -s $TG_CHK ] && cat $TG_CHK
	return 0
}

case "$1" in
	status)
		tg_status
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
		exit $rc
		;;
	upgraded)
		tg_alive && tg_stop
		tg_udp_stop; tg_tp_down
		tg_nft_down
		[ -f $TG_ON ] && tg_apply
		exit 0
		;;
	workercode)
		[ -f $TG_WKJS ] || exit 1
		sed "s/__KEY__/$( tg_wkey )/" $TG_WKJS
		;;
	workerkey)
		echo "$2" | grep -qE '^[A-Za-z0-9]{16,64}$' || { echo "ERROR: bad key"; exit 1; }
		mkdir -p /etc/zapret2-luci; ( umask 077; echo "$2" > $TG_WKEY )
		rm -f $TG_WKRUN
		;;
	worker)
		if [ "$2" = "-" ] || [ -z "$2" ]; then
			rm -f $TG_WK $TG_WKRUN
		else
			good=; bad=
			for a in $( echo "$2" | tr 'A-Z,;' 'a-z  ' ); do
				h=$( echo "$a" | sed 's|^[a-z]*://||; s|[/?#].*$||; s|:.*$||' )
				tg_valid "$h" || { echo "ERROR: bad address: $a"; exit 1; }
				if tg_wk_probe "$h" "$( tg_wkey )" >/dev/null; then good="$good $h"; else bad="$bad $h"; fi
			done
			[ -z "$bad" ] || { echo "ERROR: does not answer to the key of this router:$bad (deploy the code of the page as it is)"; exit 1; }
			[ -n "$good" ] || { echo "ERROR: no address"; exit 1; }
			mkdir -p /etc/zapret2-luci; echo $good | tr ' ' '\n' | head -n 16 > $TG_WK
		fi
		rm -f $TG_WKRUN
		if [ -f $TG_ON ]; then tg_stop; tg_apply; fi
		;;
	turncheck)
		tg_sock || { echo "no ucode socket module"; exit 1; }
		[ -s $TG_WK ] || { echo "no Worker set"; exit 1; }
		tg_wk_run || { echo "the Worker does not answer"; exit 1; }
		tg_turn_creds force || { echo "the Worker gives no TURN credentials: $( cat /tmp/zapret2.d/tg.turnerr 2>/dev/null )"; exit 1; }
		echo "the Worker gave TURN credentials"
		peers=$( { echo "$TG_CHECKPEERS" | tr ',' '\n'; nft list set inet $TG_T tgudp 2>/dev/null | tr ',{' '\n\n' | sed -n -E 's/^[^0-9]*([0-9]+(\.[0-9]+){3}) \. ([0-9]+).*/\1:\3/p'; } | grep -E '^[0-9.]+:[0-9]+$' | sort -u | head -n 6 | tr '\n' ',' | sed 's/,$//' )
		ucode "$TG_UUC" '' T=$TG_TURNSRV Cf=$TG_TURN X=$peers
		;;
	calls)
		case "$2" in
			on) mkdir -p /etc/zapret2-luci; : > $TG_CALLS ;;
			off) rm -f $TG_CALLS ;;
			*) echo "usage: tg.sh calls on|off"; exit 1 ;;
		esac
		[ -f $TG_ON ] && tg_apply
		;;
	relearn)
		rm -f $TG_LEARNED
		tg_stop; tg_nft_down
		[ -f $TG_ON ] && tg_apply
		;;
	clean)
		tg_tp_down; tg_nft_down; tg_stop; tg_udp_stop
		rm -f $TG_UP $TG_CHK /tmp/zapret2.d/tg.err; rmdir $TG_LOCK 2>/dev/null
		;;
	*)
		echo "usage: tg.sh status|on|off|domain <name[,name]|->|worker <address[,address]|->|workercode|calls on|off|turncheck|check|relearn|tick"
		exit 1
		;;
esac
