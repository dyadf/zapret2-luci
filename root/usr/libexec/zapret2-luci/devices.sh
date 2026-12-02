#!/bin/sh

EXE_DIR=$(cd "$(dirname "$0")" 2>/dev/null || exit 1; pwd)
[ -f "$EXE_DIR/comfunc.sh" ] || { echo "ERROR: file $EXE_DIR/comfunc.sh not found!"; exit 1; }
. $EXE_DIR/comfunc.sh

DEV_TABLE=zapret2_luci_dev
DEV_CTX=${ZAPRET2_DEV_CTX:-0x01000000}

DEV_PAUSE=/tmp/zapret2.d/dev-pause
dev_now() { echo "${DEV_TEST_NOW:-$( date +%s )}"; }

paused()
{
	[ -s $DEV_PAUSE ] || return 0
	awk -F'|' -v N="$( dev_now )" '$2 + 0 > N + 0' $DEV_PAUSE > $DEV_PAUSE.n 2>/dev/null
	if [ -s $DEV_PAUSE.n ]; then mv -f $DEV_PAUSE.n $DEV_PAUSE; else rm -f $DEV_PAUSE $DEV_PAUSE.n; return 0; fi
	cut -d'|' -f1 $DEV_PAUSE
}

kind()
{
	if echo "$1" | grep -qE '^([0-9]{1,3}\.){3}[0-9]{1,3}(/([0-9]|[12][0-9]|3[0-2]))?$'; then
		echo "${1%%/*}" | awk -F. '{ for (i = 1; i <= 4; i++) if ($i + 0 > 255) exit 1 }' && echo 4
	elif echo "$1" | grep -qiE '^([0-9a-f]{2}[:-]){5}[0-9a-f]{2}$'; then
		echo m
	elif echo "$1" | grep -qiE '^[0-9a-f:]*:[0-9a-f:]*(/([0-9]|[1-9][0-9]|1[01][0-9]|12[0-8]))?$'; then
		echo 6
	fi
}

elems()
{
	local e out=
	for e in $( uci -q get $ZAPRET_CFG_SEC.$1 ) $( [ "$1" = DEV_EXCLUDE ] && paused ); do
		[ "$( kind "$e" )" = "$2" ] || continue
		[ "$2" = m ] && e=$( echo "$e" | tr 'A-F-' 'a-f:' )
		case ", $out, " in *", $e, "*) continue ;; esac
		out="$out${out:+, }$e"
	done
	echo "$out"
}

gelems()
{
	local e want out=
	want=$( dev_strats | awk -F'|' -v N="$1" '$1 == N { print substr($0, length($1) + length($2) + 3) }' )
	[ -n "$want" ] || return 0
	for e in $( dev_strat_lines | awk -v S="$want" '{ i = index($0, "|"); if (i > 1 && substr($0, i + 1) == S) print substr($0, 1, i - 1) }' ); do
		[ "$( kind "$e" )" = "$2" ] || continue
		[ "$2" = m ] && e=$( echo "$e" | tr 'A-F-' 'a-f:' )
		case ", $out, " in *", $e, "*) continue ;; esac
		out="$out${out:+, }$e"
	done
	echo "$out"
}

one_set()
{
	[ -n "$3" ] || return 0
	local flags=
	[ "$2" = ether_addr ] || flags=" flags interval; auto-merge;"
	echo "	set $1 { type $2;$flags elements = { $3 } }"
}

do_clear() { nft delete table inet $DEV_TABLE 2>/dev/null; return 0; }

do_apply()
{
	local dm e x4 x6 xm i mk g4 g6 gm gsets= grules= any= pk dmp clr
	command -v nft >/dev/null 2>&1 || { echo "no nft on this system: per-device rules are not available"; return 0; }
	for e in $( uci -q get $ZAPRET_CFG_SEC.DEV_EXCLUDE ) $( dev_strat_lines | cut -d'|' -f1 ); do
		[ -n "$( kind "$e" )" ] || echo "WARNING: not an address, a subnet or a MAC, skipped: $e"
	done
	x4=$( elems DEV_EXCLUDE 4 ); x6=$( elems DEV_EXCLUDE 6 ); xm=$( elems DEV_EXCLUDE m )
	for i in $( dev_strats | cut -d'|' -f1 ); do
		mk=$( dev_strats | awk -F'|' -v N="$i" '$1 == N { print $2 }' )
		g4=$( gelems $i 4 ); g6=$( gelems $i 6 ); gm=$( gelems $i m )
		any="$any$g4$g6$gm"
		gsets="$gsets$( one_set gr${i}_4 ipv4_addr "$g4"; one_set gr${i}_6 ipv6_addr "$g6"; one_set gr${i}_m ether_addr "$gm" )
"
		[ -n "$g4" ] && grules="$grules		ip saddr @gr${i}_4 meta mark set meta mark or $mk
"
		[ -n "$g6" ] && grules="$grules		ip6 saddr @gr${i}_6 meta mark set meta mark or $mk
"
		[ -n "$gm" ] && grules="$grules		ether saddr @gr${i}_m meta mark set meta mark or $mk
"
	done
	pk=; pk_active && pk=1
	if [ -z "$x4$x6$xm$any$pk" ]; then
		do_clear
		echo "no per-device rules"
		return 0
	fi
	dm=$( cfg_file_get_param "$ZAPRET_CONFIG" DESYNC_MARK 2>/dev/null ); dm=${dm:-0x40000000}
	{
		echo "table inet $DEV_TABLE"
		echo "delete table inet $DEV_TABLE"
		echo "table inet $DEV_TABLE {"
		one_set ex4 ipv4_addr "$x4"; one_set ex6 ipv6_addr "$x6"; one_set exm ether_addr "$xm"
		printf '%s' "$gsets" | grep .
		echo "	chain devmark {"
		echo "		type filter hook forward priority mangle; policy accept;"
		printf '%s' "$grules"
		[ -n "$pk" ] && echo "		meta l4proto { tcp, udp } th dport 443 meta mark set meta mark or $PK_MARK"
		[ -n "$x4" ] && echo "		ip saddr @ex4 meta mark set meta mark or $dm ct mark set ct mark or $DEV_CTX"
		[ -n "$x6" ] && echo "		ip6 saddr @ex6 meta mark set meta mark or $dm ct mark set ct mark or $DEV_CTX"
		[ -n "$xm" ] && echo "		ether saddr @exm meta mark set meta mark or $dm ct mark set ct mark or $DEV_CTX"
		echo "	}"
		if [ -n "$x4$x6$xm" ]; then
			echo "	chain devreply {"
			echo "		type filter hook prerouting priority mangle; policy accept;"
			echo "		ct mark and $DEV_CTX != 0 meta mark set meta mark or $dm"
			echo "	}"
		fi
		if [ -n "$pk" ]; then
			dmp=$( cfg_file_get_param "$ZAPRET_CONFIG" DESYNC_MARK_POSTNAT 2>/dev/null ); dmp=${dmp:-0x20000000}
			clr=$( printf '0x%08x' $(( 0xffffffff ^ ( dm | dmp ) )) )
			echo "	chain luci_pkrst {"
			echo "		type filter hook output priority -402; policy accept;"
			echo "		meta mark and $PK_MARK != 0 tcp sport 443 tcp flags & rst == rst meta mark set meta mark and $clr"
			echo "	}"
		fi
		echo "}"
	} > /tmp/zapret2.d/devices.nft
	if nft -f /tmp/zapret2.d/devices.nft 2> /tmp/zapret2.d/devices.err; then
		echo "per-device rules applied"
		rm -f /tmp/zapret2.d/devices.err
		return 0
	fi
	echo "ERROR: the per-device rules were not accepted: $( head -n 2 /tmp/zapret2.d/devices.err | tr '\n' ' ' )"
	return 1
}

do_pause()
{
	local e=$1 m=$2 k until
	k=$( kind "$e" )
	[ -n "$k" ] || { echo "ERROR: not an address, a subnet or a MAC: $e"; return 2; }
	case "$m" in ''|*[!0-9]*) echo "ERROR: minutes must be 1..1440"; return 2 ;; esac
	[ "$m" -ge 1 ] && [ "$m" -le 1440 ] || { echo "ERROR: minutes must be 1..1440"; return 2; }
	[ "$k" = m ] && e=$( echo "$e" | tr 'A-F-' 'a-f:' )
	until=$(( $( dev_now ) + m * 60 ))
	{ grep -v "^$e|" $DEV_PAUSE 2>/dev/null; echo "$e|$until"; } > $DEV_PAUSE.n
	mv -f $DEV_PAUSE.n $DEV_PAUSE
	do_apply || return 1
	[ -n "$DEV_TEST_NOW" ] || bg_run /tmp/zapret2.d/dev-pause.pid "sleep $(( m * 60 + 2 )); $EXE_DIR/devices.sh apply" 2>/dev/null
	echo "left alone for $m minutes: $e"
}

do_resume()
{
	local e=$1
	[ "$( kind "$e" )" = m ] && e=$( echo "$e" | tr 'A-F-' 'a-f:' )
	grep -q "^$e|" $DEV_PAUSE 2>/dev/null || { echo "not paused: $e"; return 0; }
	grep -v "^$e|" $DEV_PAUSE > $DEV_PAUSE.n; mv -f $DEV_PAUSE.n $DEV_PAUSE
	[ -s $DEV_PAUSE ] || rm -f $DEV_PAUSE
	do_apply || return 1
	echo "zapret2 handles it again: $e"
}

do_status()
{
	local e
	paused >/dev/null
	[ -s $DEV_PAUSE ] && awk -F'|' -v N="$( dev_now )" '{ print "pause|" $1 "|" $2 "|" $2 - N }' $DEV_PAUSE
	for e in $( uci -q get $ZAPRET_CFG_SEC.DEV_EXCLUDE ); do echo "exclude|$e"; done
	dev_strats > "/tmp/zapret2.d/dev.st.$$"
	dev_strat_lines | awk -v F="/tmp/zapret2.d/dev.st.$$" 'BEGIN { while ((getline l < F) > 0) { a = index(l, "|"); b = index(substr(l, a + 1), "|"); sl[substr(l, a + b + 1)] = substr(l, 1, a - 1) } }
		{ i = index($0, "|"); if (i < 2) next; st = substr($0, i + 1); if (st in sl) print "own|" substr($0, 1, i - 1) "|" sl[st] "|" st }'
	rm -f "/tmp/zapret2.d/dev.st.$$"
	if nft list table inet $DEV_TABLE >/dev/null 2>&1; then echo "table|on"; else echo "table|off"; fi
	echo "mark|$DEV_MARK"
}

do_hosts()
{
	local t=$DEV_TEST_DIR lf
	{
		if [ -n "$t" ]; then
			sed 's/^/R /' "$t/route" 2>/dev/null
			sed 's/^/N /' "$t/neigh" 2>/dev/null
			sed 's/^/S /' "$t/dhcp" 2>/dev/null
			sed 's/^/L /' "$t/leases" 2>/dev/null
			cat "$t"/hosts/* 2>/dev/null | sed 's/^/H /'
		else
			{ ip -4 route show default; ip -6 route show default; } 2>/dev/null | sed 's/^/R /'
			ip neigh show 2>/dev/null | sed 's/^/N /'
			uci -q show dhcp | sed 's/^/S /'
			for lf in $( { uci -q show dhcp | sed -n "s/^dhcp\.[^.=]*\.leasefile='\(.*\)'$/\1/p"; echo /tmp/dhcp.leases; } | sort -u ); do
				[ -f "$lf" ] && sed 's/^/L /' "$lf"
			done
			cat /tmp/hosts/* 2>/dev/null | sed 's/^/H /'
		fi
	} | awk '
	function mac(m) { m = tolower(m); gsub("-", ":", m); return (m ~ /^([0-9a-f][0-9a-f]:)+[0-9a-f][0-9a-f]$/ && length(m) == 17) ? m : "" }
	function clean(n) { gsub(/[|\r\t]/, "_", n); return (n == "*") ? "" : n }
	function addip(m, a) {
		known[m] = 1
		if (a ~ /:/) {
			if (a ~ /^fe80:/ || index(" " i6[m] " ", " " a " ")) return
			i6[m] = i6[m] (i6[m] == "" ? "" : " ") a
		} else if (a ~ /^[0-9.]+$/ && !index(" " i4[m] " ", " " a " "))
			i4[m] = i4[m] (i4[m] == "" ? "" : " ") a
	}
	$1 == "R" { for (i = 2; i < NF; i++) if ($i == "dev") wan[$(i + 1)] = 1; next }
	$1 == "N" {
		d = ""; m = ""; st = $NF
		for (i = 3; i < NF; i++) { if ($i == "dev") d = $(i + 1); if ($i == "lladdr") m = mac($(i + 1)) }
		if (m == "" || (d in wan) || st == "FAILED" || st == "INCOMPLETE") next
		addip(m, $2); seen[m] = 1
		next
	}
	$1 == "S" {
		l = substr($0, 3); eq = index(l, "="); k = substr(l, 1, eq - 1); v = substr(l, eq + 1)
		gsub("\047", "", v)
		n = split(k, kp, "."); sec = kp[2]
		if (n == 2) { stype[sec] = v; next }
		if (kp[3] == "name") sname[sec] = v
		else if (kp[3] == "ip") sip[sec] = v
		else if (kp[3] == "mac") smac[sec] = v
		next
	}
	$1 == "L" { m = mac($3); if (m == "") next; addip(m, $4); n = clean($5); if (n != "" && !(m in lname)) lname[m] = n; next }
	$1 == "H" && NF >= 3 && $2 !~ /^#/ { hname[$2] = clean($3); next }
	END {
		for (sec in stype) {
			if (stype[sec] != "host") continue
			c = split(smac[sec], ms, " ")
			for (j = 1; j <= c; j++) {
				m = mac(ms[j]); if (m == "") continue
				known[m] = 1
				if (sname[sec] != "") nm[m] = clean(sname[sec])
				addip(m, sip[sec])
			}
		}
		for (m in known) {
			n = nm[m]; if (n == "") n = lname[m]
			c = split(i4[m] " " i6[m], as, " ")
			for (j = 1; j <= c && n == ""; j++) if (as[j] in hname) n = hname[as[j]]
			a4 = i4[m]; gsub(" ", ",", a4); a6 = i6[m]; gsub(" ", ",", a6)
			print (m in seen ? 0 : 1) (n == "" ? "~" : tolower(n)) "\t" "host|" m "|" n "|" a4 "|" a6 "|" (m in seen ? 1 : 0)
		}
	}' | sort | cut -f 2-
}

dev_norm() { if [ "$( kind "$1" )" = m ]; then echo "$1" | tr 'A-F-' 'a-f:'; else echo "$1"; fi; }

valid_dstrat()
{
	local w d=0
	[ ${#1} -le 2000 ] || return 1
	echo "$1" | grep -qE '^--[A-Za-z0-9 _.,:=+/<>@%#~!-]*$' || return 1
	for w in $1; do
		case "$w" in
			--lua-desync=?*) d=1 ;;
			--payload=?*|--in-range=?*|--out-range=?*) ;;
			*) return 1 ;;
		esac
	done
	[ $d = 1 ]
}

valid_dspec()
{
	local old=$IFS p k n=0 seen=
	case "$1" in --*) valid_dstrat "$1"; return $? ;; esac
	[ ${#1} -le 6000 ] || return 1
	IFS=';'; set -- $1; IFS=$old
	for p in "$@"; do
		k=${p%%=*}
		case "$k" in google|tls|quic) ;; *) return 1 ;; esac
		case " $seen " in *" $k "*) return 1 ;; esac
		seen="$seen $k"
		valid_dstrat "${p#*=}" || return 1
		n=$((n + 1))
	done
	[ $n -ge 1 ]
}

dspec_norm()
{
	case "$1" in --*) echo "$1"; return 0 ;; esac
	echo "$1" | tr ';' '\n' | awk '{ i = index($0, "="); v[substr($0, 1, i - 1)] = substr($0, i + 1) }
		END { if (("tls" in v) && !("google" in v) && !("quic" in v)) { print v["tls"]; exit }
			s = ""; n = split("google tls quic", o, " ")
			for (j = 1; j <= n; j++) if (o[j] in v) s = s (s == "" ? "" : ";") o[j] "=" v[o[j]]
			print s }'
}

dev_lists()
{
	local l x
	uci -q delete $ZAPRET_CFG_SEC.DEV_STRAT
	printf '%s\n' "$1" | while IFS= read -r l; do [ -n "$l" ] && uci add_list "$ZAPRET_CFG_SEC.DEV_STRAT=$l"; done
	uci -q delete $ZAPRET_CFG_SEC.DEV_EXCLUDE
	for x in $2; do uci add_list "$ZAPRET_CFG_SEC.DEV_EXCLUDE=$x"; done
}

do_set()
{
	local e m=$2 s=$3 old_s old_x new_s new_x x n rc
	[ -n "$( kind "$1" )" ] || { echo "ERROR: not an address, a subnet or a MAC: $1"; return 2; }
	e=$( dev_norm "$1" )
	case "$m" in
		default|exclude) s= ;;
		own) valid_dspec "$s" || { echo "ERROR: a strategy of a device is nfqws2 actions only (--payload= --lua-desync= --in-range= --out-range=, at least one --lua-desync), without filters, --new, quotes, \$ or a backslash; several profiles as google=<strategy>;tls=<strategy>;quic=<strategy>: $s"; return 2; }
		     s=$( dspec_norm "$s" ) ;;
		*) echo "usage: devices.sh set <entry> default|exclude|own <strategy>"; return 2 ;;
	esac
	old_s=$( dev_strat_lines ); old_x=$( uci -q get $ZAPRET_CFG_SEC.DEV_EXCLUDE )
	new_s=$( printf '%s\n' "$old_s" | awk -v E="$e" 'NF { i = index($0, "|"); if (substr($0, 1, i - 1) != E) print }'; [ "$m" = own ] && echo "$e|$s" )
	new_x=; for x in $old_x; do [ "$( dev_norm "$x" )" = "$e" ] || new_x="$new_x $x"; done
	[ "$m" = exclude ] && new_x="$new_x $e"
	n=$( printf '%s\n' "$new_s" | awk 'NF { s = substr($0, index($0, "|") + 1); if (!(s in k)) { k[s] = 1; c++ } } END { print c + 0 }' )
	if [ "$n" -gt "$DEV_SLOTS" ]; then
		echo "ERROR: $DEV_SLOTS different strategies at most (each needs a mark of its own): give this device a strategy another device has, or free one"
		return 3
	fi
	dev_lists "$new_s" "$new_x"
	uci commit $ZAPRET_CFG_NAME
	if [ "$new_s" = "$old_s" ]; then
		do_apply || return 1
	else
		"$EXE_DIR/safe-apply.sh" apply 0 auto
		rc=$?
		if [ $rc != 0 ]; then
			dev_lists "$old_s" "$old_x"
			uci commit $ZAPRET_CFG_NAME
			do_apply >/dev/null
			echo "ERROR: not applied, the devices are left as they were"
			return 1
		fi
		do_apply >/dev/null || return 1
	fi
	case "$m" in
		default) echo "$e: like the other devices" ;;
		exclude) echo "$e: left alone by zapret2" ;;
		own)     echo "$e: its own strategy: $s" ;;
	esac
}

do_strats()
{
	local cur p f
	cur=$( uci -q get $ZAPRET_CFG_SEC.NFQWS2_OPT | opt_fold | awk "$OPT_AWK"'END {
		opt_parse(OPT_TEXT); m = split("tls google quic", K, " ")
		for (q = 1; q <= m; q++) { t = opt_find(K[q]); if (!t) continue
			n = split(PROF[t], w, " "); s = ""; for (i = 1; i <= n; i++) if (opt_action(w[i])) s = s (s == "" ? "" : " ") w[i]
			if (s == "") continue
			if (K[q] == "tls") print "cur|" s; else print "curp|" K[q] "|" s } }' )
	[ -n "$cur" ] && echo "$cur"
	for p in autotune blockcheck catalog; do
		f=/tmp/zapret2.d/at.$p.res
		[ -s $f ] || continue
		awk -F'|' -v P=$p '
			function norm(x,   n, w, i, r) { n = split(x, w, " "); r = ""; for (i = 1; i <= n; i++) r = r (r == "" ? "" : " ") w[i]; return r }
			$1 == "#confirmed" { conf[$2, norm(substr($0, length($1 $2) + 3))] = 1; next }
			($1 == "tls" || $1 == "google" || $1 == "quic" || $1 ~ /^p[0-9]+$/) && $2 + 0 > 0 { s = norm(substr($0, length($1 $2 $3 $4 $5) + 6))
				if (s ~ /--payload=[^ ]*(discord|stun)/) next
				if ($1 == "quic" && s !~ /--payload=[^ ]*quic/) next
				if ($1 != "quic" && s ~ /--payload=[^ ]*quic/) next
				n = split(s, w, " "); for (i = 1; i <= n; i++) if (w[i] !~ /^--(payload|lua-desync|in-range|out-range)=./) next
				nr++; pr[nr] = $1; ok[nr] = $2 + 0; tot[nr] = $3 + 0; ms[nr] = $4 + 0; st[nr] = s }
			END { for (i = 1; i <= nr; i++) { c = ((pr[i], st[i]) in conf) ? 1 : 0
				printf "%d%d%04d%07d\tfound|%s|%d/%d|%d|%d|%s|%s\n", 1 - c, (ok[i] == tot[i] ? 0 : 1), 9999 - ok[i], ms[i], P, ok[i], tot[i], ms[i], c, pr[i], st[i] } }' $f
	done | sort | cut -f 2- | awk -F'|' -v C="$cur" '
		BEGIN { n = split(C, l, "\n"); for (i = 1; i <= n; i++) {
			if (l[i] ~ /^cur\|/) k["tls", substr(l[i], 5)] = 1
			else { split(l[i], f, "|"); k[f[2], substr(l[i], length(f[2]) + 7)] = 1 } } }
		{ s = $0; for (i = 1; i <= 6; i++) s = substr(s, index(s, "|") + 1)
		  if (($6, s) in k || ($2, $6, s) in d) next; d[$2, $6, s] = 1; print }' | head -n 600
}

do_preview()
{
	local s
	valid_dspec "$1" || { echo "ERROR: not a strategy of a device"; return 2; }
	s=$( dspec_norm "$1" )
	dev_opt_preview "$s"
}

do_migrate()
{
	local g opt s e n
	g=$( uci -q get $ZAPRET_CFG_SEC.DEV_GROUP ) || return 0
	opt=$( uci -q get $ZAPRET_CFG_SEC.NFQWS2_OPT )
	s=$( printf '%s\n' "$opt" | opt_fold | awk -v M="--filter-mark=0x04000000/0x04000000" "$OPT_AWK"'END {
		opt_parse(OPT_TEXT)
		for (k = 1; k <= NP; k++) { if (index(" " PROF[k] " ", " " M " ") == 0 || opt_classify(PROF[k]) != "tls") continue
			n = split(PROF[k], w, " "); s = ""; for (i = 1; i <= n; i++) if (opt_action(w[i])) s = s (s == "" ? "" : " ") w[i]
			print s; exit } }' )
	if [ -n "$s" ] && valid_dstrat "$s"; then
		for e in $g; do
			[ -n "$( kind "$e" )" ] || continue
			dev_strat_lines | grep -q "^$( dev_norm "$e" )|" || uci add_list "$ZAPRET_CFG_SEC.DEV_STRAT=$( dev_norm "$e" )|$s"
		done
	fi
	if printf '%s\n' "$opt" | grep -q -- "--filter-mark=0x04000000/0x04000000"; then
		n=$( printf '%s\n' "$opt" | opt_fold | awk -v M="--filter-mark=0x04000000/0x04000000" "$OPT_AWK"'END {
			opt_parse(OPT_TEXT)
			for (k = 1; k <= NP; k++) if (index(" " PROF[k] " ", " " M " ")) { PROF[k] = ""; SEP[k] = ""; drop = 1 }
			for (k = NP; k >= 1; k--) if (PROF[k] != "") { SEP[k] = ""; break }
			opt_print() }' )
		uci set "$ZAPRET_CFG_SEC.NFQWS2_OPT=
$n
"
	fi
	uci -q delete $ZAPRET_CFG_SEC.DEV_GROUP
	uci commit $ZAPRET_CFG_NAME
	echo "the devices of the old group: $g -> each with its strategy ($( [ -n "$s" ] && echo "$s" || echo "none, they had the general one" ))"
}

case "$1" in
	apply)   do_apply ;;
	clear)   do_clear ;;
	status)  do_status ;;
	hosts)   do_hosts ;;
	pause)   do_pause "$2" "$3" ;;
	resume)  do_resume "$2" ;;
	set)     do_set "$2" "$3" "$4" ;;
	strats)  do_strats ;;
	preview) do_preview "$2" ;;
	migrate) do_migrate ;;
	*)       echo "usage: devices.sh apply | clear | status | hosts | pause <entry> <minutes> | resume <entry> | set <entry> default|exclude|own <strategy> | strats | preview <strategy> | migrate"; exit 2 ;;
esac
exit $?
