#!/bin/sh

EXE_DIR=$(cd "$(dirname "$0")" 2>/dev/null || exit 1; pwd)
[ -f "$EXE_DIR/comfunc.sh" ] || { echo "ERROR: file $EXE_DIR/comfunc.sh not found!"; exit 1; }
. $EXE_DIR/comfunc.sh

PS_CFG=${PK_PODKOP:-/etc/config/podkop}
PS_UCI=${PK_UCI:-uci}
PS_T=zapret2_luci_pksrv
# mangle_output (-150) must see the exact outbound mark before we OR in DESYNC_MARK.
PS_PRIO=-148
PS_SIG=/tmp/zapret2.d/pksrv.sig
PS_MARKER="zapret2-luci-pksrv"

ps_dm() { local d; d=$( cfg_file_get_param "$ZAPRET_CONFIG" DESYNC_MARK 2>/dev/null ); echo "${d:-0x40000000}"; }

ps_ip4() { echo "$1" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$'; }

ps_fake() { case "$1" in 198.18.*|198.19.*) return 0 ;; esac; return 1; }

ps_hosts()
{
	[ -f "$PS_CFG" ] || return 0
	$PS_UCI -q show podkop 2>/dev/null | awk -F= '
		/^podkop\.[A-Za-z0-9_]+\.(proxy_string|selector_proxy_links|urltest_proxy_links|urltest_fallback_links)=/ {
			v = substr($0, length($1) + 2); gsub(/\047/, " ", v); n = split(v, a, " ")
			for (i = 1; i <= n; i++) {
				s = a[i]; if (s !~ /^[a-z0-9+.-]+:\/\//) continue
				sub(/^[a-z0-9+.-]+:\/\//, "", s); sub(/[\/?#].*$/, "", s); sub(/^.*@/, "", s)
				if (s ~ /^\[/) continue
				sub(/:[0-9]+$/, "", s)
				if (s != "") print s
			}
		}
		/^podkop\.[A-Za-z0-9_]+\.outbound_json=/ {
			v = $0
			while (match(v, /"server" *: *"[^"]+"/)) { s = substr(v, RSTART, RLENGTH); sub(/^"server" *: *"/, "", s); sub(/"$/, "", s); print s; v = substr(v, RSTART + RLENGTH) }
		}' | tr 'A-Z' 'a-z' | grep -E '^[a-z0-9.-]+$' | awk '!s[$0]++'
}

ps_ask()
{
	local s
	if [ -n "$PS_DNS" ]; then cat "$PS_DNS/$1" 2>/dev/null; return; fi
	for s in 127.0.0.1 $( $PS_UCI -q get podkop.settings.bootstrap_dns_server 2>/dev/null | sed 's/:[0-9]*$//' ); do
		nslookup "$1" "$s" 2>/dev/null | awk '/^Name:/ { f = 1 } f && /^Address/ { print $NF }'
	done
}

ps_resolve()
{
	local h a
	for h in $( ps_hosts ); do
		if ps_ip4 "$h"; then echo "$h"; else ps_ask "$h"; fi
	done | while read -r a; do ps_ip4 "$a" && ! ps_fake "$a" && echo "$a"; done | sort -u | head -n 32
}

ps_on() { nft list table inet $PS_T >/dev/null 2>&1; }

do_apply()
{
	local ips e sig
	command -v nft >/dev/null 2>&1 || return 0
	ips=$( ps_resolve )
	if [ -z "$ips" ]; then
		[ -n "$PS_KEEP" ] && ps_on && return 0
		nft delete table inet $PS_T 2>/dev/null; rm -f $PS_SIG
		return 0
	fi
	sig="$PS_PRIO $( ps_dm ) $( echo $ips )"
	ps_on && [ "$( cat $PS_SIG 2>/dev/null )" = "$sig" ] && return 0
	e=$( echo "$ips" | awk '{ printf "%s%s", (NR > 1 ? ", " : ""), $0 }' )
	nft -f - <<-EOF || return 1
	table inet $PS_T
	delete table inet $PS_T
	table inet $PS_T {
		set srv4 { type ipv4_addr; elements = { $e } }
		chain luci_pksrv {
			type filter hook output priority $PS_PRIO; policy accept;
			ip daddr @srv4 counter meta mark set meta mark or $( ps_dm )
		}
	}
	EOF
	echo "$sig" > $PS_SIG
}

do_status()
{
	[ -f "$PS_CFG" ] || { echo "podkop|none"; return 0; }
	if ps_on; then echo "active|1"; else echo "active|0"; fi
	echo "servers|$( nft list set inet $PS_T srv4 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+' | grep -c . )"
	ps_on && nft list chain inet $PS_T luci_pksrv 2>/dev/null | awk '/counter/ { for (i = 1; i <= NF; i++) if ($i == "packets") print "packets|" $(i + 1) }'
	return 0
}

case "$1" in
	apply)
		do_apply
		w=0; [ -f "$PS_CFG" ] && w=1
		h=0; grep -q "$PS_MARKER" $CRONTAB_FILE 2>/dev/null && h=1
		[ $w = $h ] || cron_task "$PS_MARKER" $w "*/10 * * * *" "*/10 * * * *" "$0" refresh
		;;
	refresh) PS_KEEP=1 do_apply ;;
	status) do_status ;;
	*) echo "usage: podkop-srv.sh apply|refresh|status"; exit 2 ;;
esac
exit 0
