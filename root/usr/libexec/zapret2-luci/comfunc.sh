#!/bin/sh

LUCI_DIR=/usr/libexec/zapret2-luci

ZAPRET_BASE=/opt/zapret2
ZAPRET_INITD=/etc/init.d/zapret2

ZAP_LOG_TAG=ZAPRET2

ZAPRET_CONFIG="$ZAPRET_BASE/config"
ZAPRET_CONFIG_NEW="$ZAPRET_BASE/config.new"
ZAPRET_CONFIG_DEF="$ZAPRET_BASE/config.default"

ZAPRET_CFG_NAME=zapret2
ZAPRET_CFG=/etc/config/$ZAPRET_CFG_NAME
ZAPRET_CFG_SEC=$ZAPRET_CFG_NAME.config

CRONTAB_FILE="/etc/crontabs/root"
AUTOUPD_MARKER="zapret2-luci-autoupdate"
AUTOUPD_SCRIPT="$LUCI_DIR/autoupdate.sh"
HLEXT_MARKER="zapret2-luci-hostlists"
HLEXT_SCRIPT="$LUCI_DIR/hostlist-ext.sh"
CATALOG_MARKER="zapret2-luci-catalogs"
CATALOG_SCRIPT="$LUCI_DIR/catalog.sh"
WATCH_MARKER="zapret2-luci-watch"
WATCH_SCRIPT="$LUCI_DIR/diag.sh"
SC_MARKER="zapret2-luci-skipcache"
SC_AUTO=/etc/zapret2-luci/skipcache.auto
YT_NODES=/tmp/zapret2.d/yt-nodes
FF_NETS=/etc/zapret2-luci/fastfail.nets
FF_CD="$ZAPRET_BASE/init.d/openwrt/custom.d/50-luci-fastfail"
FF_MODES=/etc/zapret2-luci/fastfail.modes
FF_WIN=/etc/zapret2-luci/fastfail.win
FF_WINON=/etc/zapret2-luci/fastfail.winon
FF_WS=/etc/zapret2-luci/fastfail.ws109
FF_METHOD=/etc/zapret2-luci/fastfail.method
FF_SYNON=/etc/zapret2-luci/fastfail.synon
FF_SELF=/etc/zapret2-luci/fastfail.self
FF_BYHAND=/etc/zapret2-luci/fastfail.byhand
FF_HAND=/etc/zapret2-luci/fastfail.hand
AT_PIDFILE=/tmp/zapret2.d/autotune.pid

priv_dir()
{
	local d="$1" m="${2:-700}"
	if [ -L "$d" ] || { [ -e "$d" ] && [ ! -d "$d" ]; }; then rm -f "$d"; fi
	if [ -d "$d" ] && [ "$( ls -ldn "$d" | awk '{ print $3 }' )" != 0 ]; then rm -rf "$d"; fi
	[ -d "$d" ] || mkdir -m "$m" "$d" 2>/dev/null
	[ ! -L "$d" ] && [ -d "$d" ] && [ "$( ls -ldn "$d" | awk '{ print $3 }' )" = 0 ] || return 1
	chmod "$m" "$d"
}

ZTMP=/tmp/zapret2.d
[ -d $ZTMP ] && [ ! -L $ZTMP ] && [ "$( ls -ldn $ZTMP | awk '{ print $1 $3 }' )" = drwxr-xr-x0 ] || priv_dir $ZTMP 755 || { echo "ERROR: $ZTMP is not a directory of root"; exit 1; }

tmp_migrate()
{
	local f n p
	rm -rf $ZTMP/selfupd $ZTMP/selfupd.run $ZTMP/selfupdate.log $ZTMP/selfupdate.chk $ZTMP/selfupdate.res $ZTMP/selfupdate.pid $ZTMP/selfupdate.start.pid /tmp/zapret2-selfupd /tmp/zapret2-selfupd.run
	[ -f $ZTMP/.moved ] && return 0
	p=
	[ ! -L /tmp/zapret2-c6.pid ] && [ "$( ls -ln /tmp/zapret2-c6.pid 2>/dev/null | awk '{ print $3 }' )" = 0 ] && p=$( cat /tmp/zapret2-c6.pid 2>/dev/null )
	case "$p" in ''|*[!0-9]*) ;; *) kill "$p" 2>/dev/null ;; esac
	rm -f /tmp/zapret2-c6.pid
	for f in /tmp/zapret2-* /tmp/zapret2_*; do
		[ -L "$f" ] && continue
		[ -f "$f" ] || [ -d "$f" ] || continue
		[ "$( ls -ldn "$f" | awk '{ print $3 }' )" = 0 ] || continue
		n=${f#/tmp/zapret2?}
		case "$n" in fastfail.syn|fastfail.stat|fastfail.dev|fastfail.win|fastfail.ab|fastfail.wsab|fastfail.ws|pkill.stat|su|un|selfupd*) continue ;; esac
		[ -e "$ZTMP/$n" ] || mv "$f" "$ZTMP/$n" 2>/dev/null
	done
	: > $ZTMP/.moved
}

Z2_PREFIXES="AUTOTUNE DIAG PK STATUS LITE SAFEAPPLY CATALOG UCSOCK BLOCKCHECK CHG DEV HLEXT CURLH3"
env_guard()
{
	local tf=/etc/zapret2-luci/.envtoken tok v re
	tok=$( cat $tf 2>/dev/null )
	if [ -z "$tok" ]; then
		mkdir -p /etc/zapret2-luci
		tok=$( head -c 16 /dev/urandom | md5sum | cut -d' ' -f1 )
		( umask 077; echo "$tok" > $tf )
	fi
	if [ "$Z2_ENV" != "$tok" ]; then
		re=$( echo $Z2_PREFIXES | tr ' ' '|' )
		for v in $( env | sed -n -E "s/^(($re)_[A-Za-z0-9_]*)=.*/\\1/p" ); do unset "$v"; done
	fi
	export Z2_ENV="$tok"
}
env_guard

bg_run()
{
	local pf="$1"
	shift
	rm -f "$pf"
	start-stop-daemon -S -b -m -p "$pf" -x /bin/sh -- -c "$*"
}

at_running()
{
	local p
	p=$( cat $AT_PIDFILE 2>/dev/null )
	case "$p" in ''|*[!0-9]*) return 1 ;; esac
	if kill -0 "$p" 2>/dev/null && tr '\000' ' ' < "/proc/$p/cmdline" 2>/dev/null | grep -q 'autotune[.]sh'; then return 0; fi
	rm -f $AT_PIDFILE
	return 1
}
FF_SYNST=/tmp/zapret2-fastfail.syn
YT_AUTO_OFF=/etc/zapret2-luci/ytauto.off
SC_MODES=/etc/zapret2-luci/skipcache.modes
PIN_LIST=/etc/zapret2-luci/pin.list
PIN_OFF=/etc/zapret2-luci/pin.off
PK_DIR=${PK_DIR:-/etc/zapret2-luci/podkop-kill}
PK_HOSTS=${PK_HOSTS:-$ZAPRET_BASE/ipset/zapret-hosts-podkop.txt}
PK_EXCL=${PK_EXCL:-$ZAPRET_BASE/ipset/zapret-hosts-podkop-direct.txt}
PK_STAT=/tmp/zapret2-pkill.stat
PK_LUA=${PK_LUA:-/usr/libexec/zapret2-luci/pkill.lua}
PK_MARK=0x00800000
PK_MARKER="zapret2-luci-pkill"
PK_SCRIPT="$LUCI_DIR/podkop-kill.sh"
CATALOG_EXT_DIR="${CATALOG_EXT_DIR:-/etc/zapret2-luci}"
CATALOG_EXT="$CATALOG_EXT_DIR/catalog-ext.txt"
CATALOG_BLOBS="$CATALOG_EXT_DIR/blobs"
CATALOG_SNAPSHOT=/usr/share/zapret2-luci/catalog-ext.txt.gz
CATALOG_SNAPSHOT_BLOBS=/usr/share/zapret2-luci/blobs
Z2L_LUA_SRC="${Z2L_LUA_SRC:-/usr/share/zapret2-luci/z2l.lua}"
Z2L_LUA="$CATALOG_EXT_DIR/lua/z2l.lua"

ext_catalog()
{
	local t=/tmp/zapret2.d/catalog-snapshot.txt
	if [ -s "$CATALOG_EXT" ]; then
		echo "$CATALOG_EXT"
	elif [ -s "$CATALOG_SNAPSHOT" ]; then
		if [ ! -s $t ] || [ "$CATALOG_SNAPSHOT" -nt $t ]; then
			gunzip -c "$CATALOG_SNAPSHOT" > $t.new 2>/dev/null && mv -f $t.new $t
		fi
		[ -s $t ] && echo $t
	fi
}

TAB="$( printf '\t' )"

[ -f "$LUCI_DIR/def-cfg.sh" ] && . "$LUCI_DIR/def-cfg.sh"

zap_log()
{
	logger -p notice -t $ZAP_LOG_TAG "$@"
}

BC_SHIELD_T=zapret2_bcshield
BC_SHIELD_PORTS=62000-62999

NFQUEUE_KMOD_HINT="the kernel cannot hand packets to nfqws2 (no NFQUEUE support in nftables): install the package kmod-nft-queue"
nft_queue_ok()
{
	local rc
	nft delete table inet zapret2_qprobe 2>/dev/null
	nft -f - >/dev/null 2>&1 <<-EOF
	add table inet zapret2_qprobe
	add chain inet zapret2_qprobe out { type filter hook output priority 0; }
	add rule inet zapret2_qprobe out meta mark 0x7ffffffe queue num 65000 bypass
	EOF
	rc=$?
	nft delete table inet zapret2_qprobe 2>/dev/null
	return $rc
}

bc_shield_up()
{
	local dm
	dm=$( cfg_file_get_param "$ZAPRET_CONFIG" DESYNC_MARK 2>/dev/null )
	dm=${dm:-0x40000000}
	bc_shield_down
	nft -f - <<-EOF
	add table inet $BC_SHIELD_T
	add chain inet $BC_SHIELD_T out { type filter hook output priority -150; }
	add chain inet $BC_SHIELD_T in { type filter hook prerouting priority -150; }
	add rule inet $BC_SHIELD_T out tcp sport $BC_SHIELD_PORTS meta mark set meta mark or $dm
	add rule inet $BC_SHIELD_T out udp sport $BC_SHIELD_PORTS meta mark set meta mark or $dm
	add rule inet $BC_SHIELD_T in fib daddr type local tcp dport $BC_SHIELD_PORTS meta mark set meta mark or $dm
	add rule inet $BC_SHIELD_T in fib daddr type local udp dport $BC_SHIELD_PORTS meta mark set meta mark or $dm
	add chain inet $BC_SHIELD_T transit { type filter hook forward priority -150; }
	add rule inet $BC_SHIELD_T transit meta l4proto { tcp, udp } th dport { 80, 443 } meta mark set meta mark or $BC2_MARK
	EOF
}
BC2_MARK=0x10000000

BC_LIST_SHIPPED=/usr/share/zapret2-luci

bc_list_stamp()
{
	cat "$ZAPRET_BASE/blockcheck2.sh" $( ls "$ZAPRET_BASE"/blockcheck2.d/standard/* 2>/dev/null | sort ) 2>/dev/null | md5sum | cut -c1-32
}

bc_list_make()
{
	local out=$1 w=/tmp/zapret2.d/bclist.$$ k e bc=${BLOCKCHECK2:-$ZAPRET_BASE/blockcheck2.sh}
	[ -x "$bc" ] || return 1
	mkdir -p $w || return 1
	cat > $w/curl <<-'EOS'
	#!/bin/sh
	for a in "$@"; do
		case "$a" in
			--http3-only) exit 3 ;;
			--tlsv1.3)    exit 0 ;;
		esac
	done
	exec curl "$@"
	EOS
	chmod 755 $w/curl
	: > $w/list
	for k in tls quic; do
		case $k in
			tls)  e="ENABLE_HTTPS_TLS13=1 ENABLE_HTTP3=0" ;;
			quic) e="ENABLE_HTTPS_TLS13=0 ENABLE_HTTP3=1" ;;
		esac
		env CURL=$w/curl SIMULATE=1 SIM_SUCCESS_RATE=0 DOMAINS=localhost BATCH=1 SCANLEVEL=standard IPVS=4 \
			REPEATS=1 PARALLEL=0 ENABLE_HTTP=0 ENABLE_HTTPS_TLS12=0 $e SKIP_DNSCHECK=1 SKIP_IPBLOCK=1 \
			"$bc" </dev/null 2>/dev/null |
			sed -n 's/^- curl_test[^ ]* ipv[46] [^ ]* : [^ ]*nfqws2 //p' |
			grep -vE -- '--lua-desync=(syndata|synack|wsize|wssize|oob)' |
			awk -v K=$k '!s[$0]++ { print K "|" $0 }' >> $w/list
	done
	[ -s $w/list ] && mv -f $w/list "$out"
	rm -rf $w
	[ -s "$out" ]
}

bc_list()
{
	local st f
	st=$( bc_list_stamp )
	f="$BC_LIST_SHIPPED/bc-list.$st.gz"
	if [ -s "$f" ]; then
		[ -s /tmp/zapret2.d/bclist.$st ] || gunzip -c "$f" > /tmp/zapret2.d/bclist.$st 2>/dev/null
	else
		[ -s /tmp/zapret2.d/bclist.$st ] || bc_list_make /tmp/zapret2.d/bclist.$st
	fi
	[ -s /tmp/zapret2.d/bclist.$st ] && echo /tmp/zapret2.d/bclist.$st
}

bc_shield_down() { nft delete table inet $BC_SHIELD_T 2>/dev/null; return 0; }

kill_bc_nfqws()
{
	local d c
	for d in /proc/[0-9]*; do
		c=$( tr "\000" " " 2>/dev/null < $d/cmdline ) || continue
		case "$c" in
			*nfq2/nfqws2\ --uid\ *) kill -KILL ${d#/proc/} 2>/dev/null ;;
		esac
	done
	return 0
}

proc_tree()
{
	local d
	for d in /proc/[0-9]*; do awk '{ print $1, $4 }' $d/stat 2>/dev/null; done |
		awk -v R="$1" '{ k[$2] = k[$2] " " $1 }
			END { q = R; out = R
			      while (q != "") { n = split(q, a, " "); q = ""
			                        for (i = 1; i <= n; i++) if (a[i] in k) { q = q k[a[i]]; out = out k[a[i]] } }
			      print out }'
}

tree_kill()
{
	local t prev= i=0
	t=$( proc_tree "$1" )
	while [ $i -lt 6 ] && [ "$t" != "$prev" ]; do
		kill -STOP $t 2>/dev/null
		prev=$t
		t=$( proc_tree "$1" )
		i=$((i + 1))
	done
	kill -KILL $t 2>/dev/null
	kill -CONT $t 2>/dev/null
	return 0
}

run_limited()
{
	local limit=$1 pid wd rc
	shift
	"$@" &
	pid=$!
	( sleep $limit; kill $pid 2>/dev/null || exit 0; sleep 1; kill -9 $pid 2>/dev/null ) </dev/null >/dev/null 2>&1 &
	wd=$!
	wait $pid
	rc=$?
	kill $wd $(pgrep -P $wd 2>/dev/null) 2>/dev/null
	wait $wd 2>/dev/null
	case $rc in 137|143) return 124 ;; esac
	return $rc
}

VOICE_UDP=19294-19344,50000-50100
VOICE_FILTERS="--filter-udp=$VOICE_UDP --filter-l7=discord,stun"
VOICE_TCP=2053,2083,2087,2096,8443
VTLS_FILTERS="--filter-tcp=$VOICE_TCP --hostlist-domains=discord.media"
YT_RE='(^|\.)(youtube\.com|youtu\.be|ytimg\.com|googlevideo\.com|ggpht\.com|youtubei\.googleapis\.com|youtube\.googleapis\.com)$'

resolve_ips()
{
	local d=${1%%/*} ips
	ips=$( awk -v D="$d" '!/^[[:blank:]]*#/ { for (i = 2; i <= NF; i++) if ($i == D) print $1 }' /etc/hosts 2>/dev/null )
	if [ -n "$ips" ]; then
		echo "$ips"
		return 0
	fi
	nslookup "$d" 2>/dev/null | awk '/^Name:/ { f = 1 } f && /^Address/ { print $NF }' | sed 's/#.*//'
}

bc_run_parallel()
{
	local max=$1 spec=$2 dir=$3 main=$4
	local running= pending name l4 dom vars p f busy conflict line
	mkdir -p "$dir"
	while IFS='|' read -r name l4 dom vars; do
		[ -n "$name" ] || continue
		: > "$dir/$name.ips"
		for f in $( resolve_ips "$dom" ); do
			case "$l4" in
				tcpudp) echo "tcp $f" >> "$dir/$name.ips"; echo "udp $f" >> "$dir/$name.ips" ;;
				*)      echo "$l4 $f" >> "$dir/$name.ips" ;;
			esac
		done
	done < "$spec"
	pending=$( awk -F'|' 'NF >= 3 { print $1 }' "$spec" )
	while [ -n "$pending$running" ]; do
		busy=
		for p in $running; do
			kill -0 "${p#*:}" 2>/dev/null && busy="$busy $p"
		done
		running=$( echo $busy )
		for name in $pending; do
			set -- $running
			[ $# -ge "$max" ] && break
			conflict=0
			for p in $running; do
				if [ -s "$dir/$name.ips" ] && grep -qxF -f "$dir/${p%%:*}.ips" "$dir/$name.ips" 2>/dev/null; then
					conflict=1
					break
				fi
			done
			[ $conflict = 1 ] && continue
			line=$( awk -F'|' -v N="$name" '$1 == N { print; exit }' "$spec" )
			dom=$( echo "$line" | cut -d'|' -f3 )
			vars=$( echo "$line" | cut -d'|' -f4- )
			(
				{ env $vars DOMAINS="$dom" BATCH=1 "$BC_SCRIPT" </dev/null; echo $? > "$dir/$name.rc"; } 2>&1 |
					awk -v P="[$name] " -v RAW="$dir/$name.log" '{ print $0 > RAW; print P $0; fflush() }' >> "$main"
			) &
			running="$running $name:$!"
			pending=$( echo "$pending" | tr ' ' '\n' | grep -vx "$name" | tr '\n' ' ' )
			pending=$( echo $pending )
		done
		[ -n "$pending$running" ] && sleep 1
	done
	return 0
}

bc_summary_lines()
{
	awk '/^\* SUMMARY/ { f = 1; next } /^\* COMMON/ || /^Please note/ { f = 0 } f && NF' "$1" 2>/dev/null
}

bc_merge_summary()
{
	local dir=$1 n
	shift
	echo "* SUMMARY"
	for n in "$@"; do
		bc_summary_lines "$dir/$n.log"
	done
	if [ $# -gt 1 ]; then
		echo
		echo "* COMMON"
		for n in "$@"; do
			bc_summary_lines "$dir/$n.log" |
				awk -v D="$n" '/ : / && !/not working|working without bypass|test aborted/ {
					split($0, a, " : "); split(a[1], h, " ")
					print h[1] " " h[2] " : " substr($0, index($0, " : ") + 3) "\t" D }'
		done | sort -u | awk -F'\t' -v N=$# '{ c[$1]++ } END { for (k in c) if (c[k] == N) print k }'
	fi
}

is_valid_config()
{
	local fname=${1:-$ZAPRET_CONFIG}
	sh -n "$fname" >/dev/null 2>&1
	return $?
}

get_distrib_param()
{
	local parname=$1
	local value="__unknown__"
	local key val
	if [ -f /etc/openwrt_release ]; then
		while IFS='=' read -r key val; do
			val="${val#\'}"
			val="${val%\'}"
			val="${val#\"}"
			val="${val%\"}"
			if [ "$key" = "$parname" ]; then
				value="$val"
				break
			fi
		done < /etc/openwrt_release
	fi
	printf '%s' "$value"
}

get_cpu_arch()
{
	get_distrib_param DISTRIB_ARCH
}

CURL_H3_BIN=/opt/zapret2-luci/curl-h3

curl_h3()
{
	if curl -V 2>/dev/null | grep -q '^Features:.*HTTP3'; then
		echo curl
	elif [ -x "$CURL_H3_BIN" ]; then
		echo "$CURL_H3_BIN"
	fi
}

cfg_file_get_param()
{
	local fname="$1"
	local param="$2"
	[ -f "$fname" ] || return 1
	awk -v P="$param" '
		BEGIN { found = 0; inmul = 0; val = "" }
		{
			line = $0
			if (inmul) {
				if (line ~ /"[[:blank:]]*$/) {
					sub(/"[[:blank:]]*$/, "", line)
					val = val "\n" line
					inmul = 0
					found = 1
				} else {
					val = val "\n" line
				}
				next
			}
			sub(/^[[:blank:]]+/, "", line)
			if (substr(line, 1, 1) == "#") next
			if (index(line, P "=") != 1) next
			v = substr(line, length(P) + 2)
			q = substr(v, 1, 1)
			if (q == "\"" || q == "'\''") {
				v = substr(v, 2)
				if (q == "\"" && v ~ /"[[:blank:]]*$/) {
					sub(/"[[:blank:]]*$/, "", v); val = v; found = 1
				} else if (q == "'\''" && v ~ /'\''[[:blank:]]*$/) {
					sub(/'\''[[:blank:]]*$/, "", v); val = v; found = 1
				} else {
					val = v; inmul = 1; found = 0
				}
			} else {
				sub(/[[:blank:]]*$/, "", v)
				val = v
				found = 1
			}
		}
		END { if (found) { printf "%s", val } else { exit 1 } }
	' "$fname"
}

cfg_file_set_param()
{
	local fname="$1"
	local param="$2"
	local value="$3"
	local vtype="$4"
	local tmp="$fname.sp$$"
	local newline

	[ -f "$fname" ] || return 1
	if [ "$vtype" = "str" ]; then
		newline="$param=\"$value\""
	else
		newline="$param=$value"
	fi

	printf '%s\n' "$newline" > "$tmp.v" || return 1
	awk -v P="$param" -v NV="$tmp.v" '
		BEGIN { NEW = ""; k = 0; while ((getline l < NV) > 0) NEW = NEW (k++ ? "\n" : "") l; close(NV); placed = 0; skip = 0 }
		{
			if (skip) {
				if ($0 ~ /"[[:blank:]]*$/) skip = 0
				next
			}
			t = $0
			sub(/^[[:blank:]]+/, "", t)
			cm = 0
			if (substr(t, 1, 1) == "#") { cm = 1; sub(/^#+[[:blank:]]*/, "", t) }
			if (index(t, P "=") == 1) {
				v = substr(t, length(P) + 2)
				if (!cm && substr(v, 1, 1) == "\"" && substr(v, 2) !~ /"/) skip = 1
				if (!placed) { print NEW; placed = 1 }
				next
			}
			print $0
		}
		END {
			if (skip) { exit 2 }
			if (!placed) { print ""; print NEW }
		}
	' "$fname" > "$tmp"

	if [ $? -ne 0 ]; then
		rm -f "$tmp" "$tmp.v"
		zap_log "cfg_file_set_param: unterminated value for $param in $fname"
		return 2
	fi
	cat "$tmp" > "$fname"
	rm -f "$tmp" "$tmp.v"
	return 0
}

import_param()
{
	local param=$1
	local value
	value=$( cfg_file_get_param "${2:-$ZAPRET_CONFIG}" "$param" ) || return 1
	if [ "$param" = NFQWS2_OPT ]; then
		case "$value" in *--name=podkop_kill*) value=$( printf '%s\n' "$value" | pk_opt_strip ) ;; esac
	fi
	[ -z "$value" ] && value="$TAB"
	uci -q set "$ZAPRET_CFG_SEC.$param=$value"
	return 0
}

import_cfg_from_file()
{
	local param
	[ -f "$ZAPRET_CONFIG" ] || return 1
	for param in $( get_managed_param_list ); do
		import_param "$param"
	done
	uci commit $ZAPRET_CFG_NAME
	return 0
}

import_missing_params()
{
	local param src=$ZAPRET_CONFIG n=0
	[ -f "$src" ] || src=$ZAPRET_CONFIG_DEF
	[ -f "$src" ] || return 0
	for param in $( get_managed_param_list ); do
		uci -q get "$ZAPRET_CFG_SEC.$param" >/dev/null && continue
		import_param "$param" "$src" && n=$(( n + 1 ))
	done
	[ $n = 0 ] && return 0
	uci commit $ZAPRET_CFG_NAME
	zap_log "renew-cfg: $n parameter(s) taken from $src"
	return 0
}

restore_ipset_txt()
{
	local cfgname=$1
	if [ -f "$ZAPRET_BASE/ipset_def/$cfgname" ]; then
		cp -f "$ZAPRET_BASE/ipset_def/$cfgname" "$ZAPRET_BASE/ipset/$cfgname"
		return 0
	fi
	return 1
}

restore_all_ipset_cfg()
{
	local restored=0
	local fn
	for fn in zapret-hosts-google.txt zapret-hosts-user.txt \
	          zapret-hosts-user-exclude.txt zapret-ip-exclude.txt ; do
		restore_ipset_txt "$fn" && restored=$((restored + 1))
	done
	if [ "$restored" = "0" ]; then
		zap_log "restore_all_ipset_cfg: $ZAPRET_BASE/ipset_def not found, ipset lists left unchanged"
		return 1
	fi
	return 0
}

create_default_cfg()
{
	local opt_flags=${1:--}
	local opt_strat=$2
	local cfgname=${3:-$ZAPRET_CFG_NAME}
	local cfgfile=/etc/config/$cfgname
	rm -f $cfgfile
	touch $cfgfile
	uci set $cfgname.config=main
	set_cfg_default_values "$opt_flags" "$opt_strat" $cfgname
	return 0
}

merge_cfg_with_def_values()
{
	local cfgname=${1:-$ZAPRET_CFG_NAME}
	local cfgfile=/etc/config/$cfgname
	local NEWCFGNAME="$ZAPRET_CFG_NAME-default"
	local NEWCFGFILE="/etc/config/$NEWCFGNAME"

	local cfg_sec_name="$( uci -q get $ZAPRET_CFG_NAME.config )"
	[ -z "$cfg_sec_name" ] && create_default_cfg

	create_default_cfg "-" "" "$NEWCFGNAME"
	[ ! -f "$NEWCFGFILE" ] && return 1

	uci -m -f $cfgfile import "$NEWCFGNAME"
	uci commit "$NEWCFGNAME"
	uci -m -f "$NEWCFGFILE" import $cfgname
	uci commit $cfgname
	rm -f "$NEWCFGFILE"
	dedupe_cfg_lists "$cfgfile"
	return 0
}

dedupe_cfg_lists()
{
	local f=$1
	[ -f "$f" ] || return 0
	awk '
		/^[[:blank:]]*config[[:blank:]]/ { sec++ }
		/^[[:blank:]]*list[[:blank:]]/ { l = $0; sub(/^[[:blank:]]+/, "", l); sub(/[[:blank:]]+$/, "", l)
		                                 if ((sec SUBSEP l) in seen) next; seen[sec SUBSEP l] = 1 }
		{ print }' "$f" > "$f.dd" || { rm -f "$f.dd"; return 1; }
	cmp -s "$f" "$f.dd" || cat "$f.dd" > "$f"
	rm -f "$f.dd"
	return 0
}

cron_reload()
{
	/etc/init.d/cron restart 2>/dev/null
	return 0
}

remove_cron_task_logs()
{
	[ ! -f $CRONTAB_FILE ] && return 0
	if grep -q -e "-name '$ZAPRET_CFG_NAME+\*\.log' -size " $CRONTAB_FILE; then
		sed -i "/-name '$ZAPRET_CFG_NAME+\*.log' -size /d" $CRONTAB_FILE
		return 0
	fi
	return 1
}

insert_cron_task_logs()
{
	local daemon_log_size_max=${1:-2000}
	[ ! -f $CRONTAB_FILE ] && touch $CRONTAB_FILE
	[ ! -f $CRONTAB_FILE ] && return 1
	if ! grep -q -e "-name '$ZAPRET_CFG_NAME+\*\.log' -size " $CRONTAB_FILE; then
		case "$daemon_log_size_max" in
			''|'0'|*[!0-9]*)
				daemon_log_size_max=2000
				;;
		esac
		echo "*/1 * * * * /usr/bin/find /tmp -maxdepth 1 -type f -name '$ZAPRET_CFG_NAME+*.log' -size +${daemon_log_size_max}k -exec rm -f {} \;" >> $CRONTAB_FILE
		return 0
	fi
	return 1
}

cron_task()
{
	local marker=$1 enabled=$2 schedule=$3 def=$4 changed=0
	shift 4
	echo "$schedule" | grep -qE '^[0-9*/,-]+( [0-9*/,-]+){4}$' || schedule=$def
	if [ -f $CRONTAB_FILE ] && grep -q "$marker" $CRONTAB_FILE; then
		sed -i "/$marker/d" $CRONTAB_FILE
		changed=1
	fi
	if [ "$enabled" = "1" ] && [ -x "$1" ]; then
		[ -f $CRONTAB_FILE ] || touch $CRONTAB_FILE
		echo "$schedule $* >/dev/null 2>&1 # $marker" >> $CRONTAB_FILE
		changed=1
	fi
	[ "$changed" = "1" ] && cron_reload
	return 0
}

cron_uci()
{
	local v
	if [ "$2" = enable ]; then
		uci -q get $ZAPRET_CFG_SEC.$1_ENABLE
		return 0
	fi
	v="$( uci -q get $ZAPRET_CFG_SEC.$1_CRONTAB )"
	[ -z "$v" ] || [ "$v" = "$TAB" ] && v="$( uci -q get $ZAPRET_CFG_SEC.$1_SCHEDULE )"
	echo "$v"
}

apply_cron_task_autoupdate() { cron_task "$AUTOUPD_MARKER" "$( cron_uci AUTOUPDATE enable )" "$( cron_uci AUTOUPDATE schedule )" "0 5 * * *" "$AUTOUPD_SCRIPT"; }
apply_cron_task_hostlist()   { cron_task "$HLEXT_MARKER" "$( cron_uci HOSTLIST_EXT enable )" "$( cron_uci HOSTLIST_EXT schedule )" "0 4 * * *" "$HLEXT_SCRIPT" update; }
apply_cron_task_catalog()    { cron_task "$CATALOG_MARKER" "$( cron_uci CATALOG enable )" "$( cron_uci CATALOG schedule )" "30 4 * * 1" "$CATALOG_SCRIPT" update; }
apply_cron_task_watch()      { cron_task "$WATCH_MARKER" "$( cron_uci WATCH enable )" "$( cron_uci WATCH schedule )" "17 * * * *" "$WATCH_SCRIPT" watch; }
sc_cron_wanted()
{
	[ -f /etc/zapret2-luci/tg.on ] && return 0
	[ -f "$FF_CD" ] && return 0
	[ -x "$WATCH_SCRIPT" ] && [ ! -f $YT_AUTO_OFF ] && return 0
	if grep -qE '^\*\|(on|auto)\|' $FF_MODES 2>/dev/null; then
		[ -s $FF_NETS ] || [ -s $YT_NODES ] && return 0
	fi
	[ ! -f $PIN_OFF ] && { [ -s $PIN_LIST ] || [ -s /tmp/zapret2.d/pin.new ]; } && return 0
	[ -f $SC_MODES ] || return 0
	grep -q '^\*|off|' $SC_MODES || return 0
	grep -qE '^[^*][^|]*\|(on|auto)\|' $SC_MODES
}
apply_cron_task_skipcache()  { rm -f $SC_AUTO /tmp/zapret2.d/sc.samples; cron_task "$SC_MARKER" "$( sc_cron_wanted && echo 1 || echo 0 )" "* * * * *" "* * * * *" "$WATCH_SCRIPT" tick; }

pk_on()
{
	[ -f "${PK_PODKOP:-/etc/config/podkop}" ] || return 1
	[ "$(uci -q get $ZAPRET_CFG_SEC.PODKOP_KILL || echo 1)" = 1 ]
}

pk_active() { pk_on && [ -s "$PK_HOSTS" ] && [ -f "$PK_LUA" ]; }

apply_cron_task_pkill() { cron_task "$PK_MARKER" "$( pk_on && echo 1 || echo 0 )" "23 5 * * *" "23 5 * * *" "$PK_SCRIPT" build apply; }

apply_cron_tasks()
{
	apply_cron_task_pkill
	apply_cron_task_logs
	apply_cron_task_autoupdate
	apply_cron_task_hostlist
	apply_cron_task_catalog
	apply_cron_task_watch
	apply_cron_task_skipcache
}

apply_cron_task_logs()
{
	local daemon_log_enable="$( uci -q get $ZAPRET_CFG_SEC.DAEMON_LOG_ENABLE )"
	local daemon_log_size_max="$( uci -q get $ZAPRET_CFG_SEC.DAEMON_LOG_SIZE_MAX )"
	local changed=0
	if [ "$daemon_log_enable" = "1" ]; then
		insert_cron_task_logs "$daemon_log_size_max" && changed=1
	else
		remove_cron_task_logs && changed=1
	fi
	[ "$changed" = "1" ] && cron_reload
	return 0
}

OPT_AWK='
function opt_global(x) { return x ~ /^--(blob|lua-init)=/ || x ~ /^--ipcache-(hostname|lifetime)(=|$)/ }
function opt_filter(x) { return x ~ /^--(name|filter-[a-z0-9-]+|hostlist[a-z-]*|ipset[a-z-]*)(=|$)/ || x ~ /^<HOSTLIST/ }
function opt_action(x) { return x ~ /^--(payload|lua-desync|in-range|out-range)=/ }
function opt_parse(text,    w, n, i) {
	n = split(text, w, " "); NP = 1; PROF[1] = ""; GLOB = ""
	for (i = 1; i <= n; i++) {
		if (w[i] ~ /^--new(=|$)/) { SEP[NP] = w[i]; NP++; PROF[NP] = ""; continue }
		if (NP == 1 && opt_global(w[i])) { GLOB = GLOB (GLOB == "" ? "" : " ") w[i]; continue }
		PROF[NP] = PROF[NP] (PROF[NP] == "" ? "" : " ") w[i]
	}
	SEP[NP] = ""
}
function port443(v,    a, n, i, r) {
	if (v == "*") return 1
	n = split(v, a, ",")
	for (i = 1; i <= n; i++) {
		if (a[i] == "443") return 1
		if (split(a[i], r, "-") == 2 && r[1] + 0 <= 443 && r[2] + 0 >= 443) return 1
	}
	return 0
}
function vtport(v,    a, n, i, r, k, q) {
	q = split("2053 2083 2087 2096 8443", k, " ")
	n = split(v, a, ",")
	for (i = 1; i <= n; i++) for (j = 1; j <= q; j++) {
		if (a[i] == k[j]) return 1
		if (split(a[i], r, "-") == 2 && r[1] + 0 <= k[j] + 0 && r[2] + 0 >= k[j] + 0) return 1
	}
	return 0
}
function opt_classify(p,    t, i, n, inc, goog, tls, quic, tcp, udp, voice, vt) {
	n = split(p, t, " ")
	inc = goog = tls = quic = tcp = udp = voice = vt = 0; MK = 0
	for (i = 1; i <= n; i++) {
		if (t[i] ~ /^--filter-mark=/) MK = 1
		if (t[i] ~ /^--hostlist=/) { inc = 1; if (t[i] ~ /google/) goog = 1 }
		if (t[i] ~ /^--(hostlist-domains|hostlist-auto|ipset|ipset-ip)=/ || t[i] ~ /^<HOSTLIST/) inc = 1
		if (t[i] ~ /^--name=google/) goog = 1
		if (t[i] ~ /^--filter-l7=/) { if (t[i] ~ /tls/) tls = 1; if (t[i] ~ /quic/) quic = 1; if (t[i] ~ /[=,](discord|stun)(,|$)/) voice = 1 }
		if (t[i] ~ /^--payload=/ && t[i] ~ /[=,](discord_ip_discovery|stun)(,|$)/) voice = 1
		if (t[i] ~ /^--filter-tcp=/) { if (port443(substr(t[i], 14))) tcp = 1; else if (vtport(substr(t[i], 14))) vt = 1 }
		if (t[i] ~ /^--filter-udp=/ && port443(substr(t[i], 14))) udp = 1
	}
	INC = inc
	if (voice && !tls && !tcp) return "voice"
	if (vt && !tcp && !quic) return "vtls"
	if (goog && (tls || tcp)) return "google"
	if (tls || (tcp && !quic)) return "tls"
	if (quic || (udp && !tls)) return "quic"
	return ""
}
function opt_find(W,   k, tg, fb) {
	tg = 0; fb = 0
	for (k = 1; k <= NP; k++) {
		if (opt_classify(PROF[k]) != W || MK) continue
		if (!INC && !tg) tg = k
		if (!fb) fb = k
	}
	return tg ? tg : fb
}
function opt_print(    k) {
	if (GLOB != "") print GLOB "\n"
	for (k = 1; k <= NP; k++) {
		if (PROF[k] == "" && SEP[k] == "") continue
		print PROF[k] (SEP[k] != "" ? " " SEP[k] : "")
		if (k < NP) print ""
	}
}
{ OPT_TEXT = OPT_TEXT " " $0 }
'
opt_fold() { sed '/^[[:blank:]]*#/d' | tr '\r\n\t' '   '; }

DEV_MARK=${ZAPRET2_DEV_MARK:-0x04000000}
DEV_MASK=0x07000000
DEV_SLOTS=4

dev_strat_lines() { uci -q show $ZAPRET_CFG_SEC.DEV_STRAT 2>/dev/null | sed 's/^[^=]*=//' | grep -o "'[^']*'" | tr -d "'"; }

dev_strats()
{
	dev_strat_lines | awk -v N="$DEV_SLOTS" 'NF { i = index($0, "|"); s = substr($0, i + 1)
		if (i < 2 || s == "" || (s in k) || n >= N + 0) next
		k[s] = 1; n++; printf "%d|0x%08x|%s\n", n, 67108864 + (n - 1) * 16777216, s }'
}

DEV_INJ_AWK='END {
	opt_parse(OPT_TEXT)
	nk = split("google tls quic", KN, " ")
	for (q = 1; q <= nk; q++) {
		kd = KN[q]; t = opt_find(kd); base = ""
		if (t) { n = split(PROF[t], w, " "); for (i = 1; i <= n; i++) if (!opt_action(w[i]) && w[i] !~ /^--(name|filter-mark)=/) base = base " " w[i] }
		else if (kd == "tls") { base = " --filter-tcp=443 --filter-l7=tls"; t = 1 }
		else if (kd == "quic") { base = " --filter-udp=443 --filter-l7=quic"; t = 1 }
		AT[kd] = t; BASE[kd] = base
	}
	rest = 0; for (k = 1; k <= NP; k++) if (PROF[k] != "") rest = 1
	c = split(ST, sl, "\n")
	for (j = 1; j <= c; j++) {
		split(sl[j], f, "|"); s = substr(sl[j], length(f[1]) + length(f[2]) + 3)
		if (s ~ /^--/) s = "tls=" s
		m = split(s, part, ";")
		for (x = 1; x <= m; x++) {
			e = index(part[x], "="); kd = substr(part[x], 1, e - 1); a = substr(part[x], e + 1)
			if (!(kd in AT) || !AT[kd] || a == "") continue
			t = AT[kd]
			pre[t] = pre[t] (pre[t] == "" ? "" : " --new\n\n") "--name=dev" f[1] (kd == "tls" ? "" : "_" kd) " --filter-mark=" f[2] "/" M BASE[kd] " " a
		}
	}
	if (ONLY) {
		for (k = 1; k <= NP + 1; k++) if (pre[k] != "") { n = split(pre[k], w, " --new\n\n"); for (i = 1; i <= n; i++) print w[i] }
		exit
	}
	if (GLOB != "") print GLOB "\n"
	for (k = 1; k <= NP; k++) {
		if (pre[k] != "") { print pre[k] (rest ? " --new" : ""); if (rest) print "" }
		if (PROF[k] == "" && SEP[k] == "") continue
		print PROF[k] (SEP[k] != "" ? " " SEP[k] : "")
		if (k < NP) print ""
	}
}'

PK_INJ_AWK='END {
	opt_parse(OPT_TEXT)
	rest = 0; for (k = 1; k <= NP; k++) if (PROF[k] != "") rest = 1
	print (GLOB == "" ? "" : GLOB " ") "--lua-init=@" LUA
	print ""
	f = " --filter-mark=" M "/" M " --hostlist=" HL (EX == "" ? "" : " --hostlist-exclude=" EX)
	print "--name=podkop_kill --filter-tcp=443 --filter-l7=tls" f " --payload=tls_client_hello --lua-desync=pk_kill:stat=" ST " --new"
	print ""
	print "--name=podkop_kill_quic --filter-udp=443 --filter-l7=quic" f " --payload=quic_initial --lua-desync=pk_kill:stat=" ST (rest ? " --new" : "")
	if (rest) print ""
	for (k = 1; k <= NP; k++) {
		if (PROF[k] == "" && SEP[k] == "") continue
		print PROF[k] (SEP[k] != "" ? " " SEP[k] : "")
		if (k < NP) print ""
	}
}'

pk_opt_strip()
{
	opt_fold | awk -v LUA="--lua-init=@$PK_LUA" "$OPT_AWK"'END {
		opt_parse(OPT_TEXT)
		n = split(GLOB, g, " "); out = ""
		for (i = 1; i <= n; i++) if (g[i] != LUA) out = out (out == "" ? "" : " ") g[i]
		c = 0
		for (k = 1; k <= NP; k++) if (PROF[k] != "" && PROF[k] !~ /(^| )--name=podkop_kill(_quic)?( |$)/) keep[++c] = PROF[k]
		for (k = 1; k <= c; k++) out = out (out == "" ? "" : " ") keep[k] (k < c ? " --new" : "")
		print out
	}'
}

pk_opt_inject()
{
	local ex=
	if ! pk_active; then cat; return 0; fi
	[ -s "$PK_EXCL" ] && ex=$PK_EXCL
	opt_fold | awk -v M="$PK_MARK" -v HL="$PK_HOSTS" -v EX="$ex" -v ST="$PK_STAT" -v LUA="$PK_LUA" "$OPT_AWK$PK_INJ_AWK"
}

dev_opt_inject()
{
	local st
	st=$( dev_strats )
	if [ -z "$st" ]; then cat; return 0; fi
	opt_fold | awk -v ST="$st" -v M="$DEV_MASK" -v ONLY=0 "$OPT_AWK$DEV_INJ_AWK"
}

dev_opt_preview()
{
	local n mk
	n=$( dev_strats | awk -F'|' -v S="$1" '{ if (substr($0, length($1) + length($2) + 3) == S) print $1 "|" $2 }' | head -n 1 )
	[ -n "$n" ] || { n=$(( $( dev_strats | grep -c . ) + 1 )); n="$n|$( printf '0x%08x' $(( 67108864 + (n - 1) * 16777216 )) )"; }
	uci -q get $ZAPRET_CFG_SEC.NFQWS2_OPT | opt_fold | awk -v ST="$n|$1" -v M="$DEV_MASK" -v ONLY=1 "$OPT_AWK$DEV_INJ_AWK"
}

opt_new_check()
{
	opt_fold | awk "$OPT_AWK"'
	END {
		if (OPT_TEXT ~ /(^| )--interpreter(=| |$)/) { print "--interpreter is not a service option"; exit 1 }
		opt_parse(OPT_TEXT)
		p = 0
		for (k = 1; k <= NP; k++) {
			p++
			if (PROF[k] == "") {
				if (k == NP && NP > 1) { print "--new after the last profile: remove it (every profile but the last ends with --new)"; bad = 1 }
				else if (NP > 1 && !(k == 1 && GLOB != "")) { print "profile " p " is empty: two --new in a row"; bad = 1 }
				continue
			}
			n = split(PROF[k], t, " "); act = 0
			for (i = 1; i <= n; i++) {
				if (t[i] ~ /^--lua-desync=/) act = 1
				else if (act && opt_filter(t[i])) {
					print "--new is missing after profile " p ": " t[i] " starts another profile"
					bad = 1; p++; act = 0
				}
			}
		}
		exit bad
	}'
}

opt_blob_check()
{
	opt_fold | awk "$OPT_AWK"'
	END {
		opt_parse(OPT_TEXT)
		n = split(OPT_TEXT, w, " ")
		for (i = 1; i <= n; i++) if (w[i] ~ /^--blob=/) { x = substr(w[i], 8); sub(/:.*/, "", x); decl[x] = 1 }
		decl["fake_default_tls"] = decl["fake_default_http"] = decl["fake_default_quic"] = 1
		for (k = 1; k <= NP; k++) {
			m = split(PROF[k], t, " ")
			split("", made)
			for (i = 1; i <= m; i++) if (t[i] ~ /^--lua-desync=tls_client_hello_clone(:|$)/) {
				c = split(t[i], a, ":")
				for (j = 2; j <= c; j++) if (a[j] ~ /^blob=/) made[substr(a[j], 6)] = 1
			} else if (t[i] ~ /^--lua-desync=z2l_tls_mod(:|$)/) {
				c = split(t[i], a, ":")
				for (j = 2; j <= c; j++) if (a[j] ~ /^to=/) made[substr(a[j], 4)] = 1
			}
			for (i = 1; i <= m; i++) {
				if (t[i] !~ /^--lua-desync=/ || t[i] ~ /^--lua-desync=tls_client_hello_clone(:|$)/) continue
				c = split(t[i], a, ":")
				for (j = 2; j <= c; j++) {
					if (a[j] !~ /^(blob|pattern|seqovl_pattern|fallback)=/) continue
					x = a[j]; sub(/^[a-z_]*=/, "", x)
					if (x == "" || x ~ /^0x/ || (x in decl) || (x in made) || (x in said)) continue
					said[x] = 1
					if (x ~ /^ext_/) { print "blob " x " is used in profile " k " but not declared: add --blob=" x ":@/etc/zapret2-luci/blobs/" x ".bin to the first line"; bad = 1 }
					else print "WARNING: blob " x " (profile " k ") is not declared with --blob=" x ":..."
				}
			}
		}
		exit bad
	}'
}

decl_fix()
{
	local t n
	t=$( cat )
	if [ -z "$1" ]; then
		for n in $( printf '%s\n' "$t" | grep -oE '((blob|pattern|seqovl_pattern|fallback)=|=(-#|[#%]))ext_[A-Za-z0-9_]+' | sed 's/^[a-z_]*=//; s/^-\{0,1\}[#%]//' | sort -u ); do
			[ -f "$CATALOG_BLOBS/$n.bin" ] && continue
			[ -f "$CATALOG_SNAPSHOT_BLOBS/$n.bin" ] || continue
			mkdir -p "$CATALOG_BLOBS" && cp -f "$CATALOG_SNAPSHOT_BLOBS/$n.bin" "$CATALOG_BLOBS/"
		done
	fi
	if [ -f "$Z2L_LUA_SRC" ] && printf '%s\n' "$t" | grep -q -- '--lua-desync=z2l_'; then
		cmp -s "$Z2L_LUA_SRC" "$Z2L_LUA" || { mkdir -p "${Z2L_LUA%/*}" && cp -f "$Z2L_LUA_SRC" "$Z2L_LUA"; }
		chmod 644 "$Z2L_LUA" 2>/dev/null
		chmod 755 "${Z2L_LUA%/*}" 2>/dev/null
		chmod go+x "$CATALOG_EXT_DIR" 2>/dev/null
	fi
	printf '%s\n' "$t" | awk -v D="${1:-$CATALOG_BLOBS}" -v D2="$CATALOG_SNAPSHOT_BLOBS" \
		-v FK="$ZAPRET_BASE/files/fake" -v ZL="--lua-init=@$Z2L_LUA" '
		function isfile(f,    x) { if ((getline x < f) >= 0) { close(f); return 1 } return 0 }
		{ line[NR] = $0 }
		END {
			BI["fake_default_tls"] = BI["fake_default_http"] = BI["fake_default_quic"] = 1
			for (i = 1; i <= NR; i++) {
				n = split(line[i], w, /[[:blank:]]+/)
				for (j = 1; j <= n; j++) {
					t = w[j]
					if (t ~ /^--blob=/) { x = substr(t, 8); sub(/:.*/, "", x); if (!(x in decl)) decl[x] = t; continue }
					if (t !~ /^--lua-desync=/) continue
					m = split(substr(t, 14), a, ":")
					if (a[1] ~ /^z2l_/) usez = 1
					for (k = 2; k <= m; k++) {
						c = index(a[k], "="); if (!c) continue
						key = substr(a[k], 1, c - 1); v = substr(a[k], c + 1)
						if (a[1] == "tls_client_hello_clone" && key == "blob") { made[v] = 1; continue }
						if (a[1] ~ /^z2l_/ && key == "to") { made[v] = 1; continue }
						if (key ~ /^(blob|pattern|seqovl_pattern|fallback)$/) x = v
						else if (v ~ /^-#/) x = substr(v, 3)
						else if (v ~ /^[#%]/) x = substr(v, 2)
						else continue
						if (x !~ /^[A-Za-z_][A-Za-z0-9_]*$/ || (x in used)) continue
						used[x] = 1; order[++cnt] = x
					}
				}
			}
			add = ""
			if (usez) add = ZL
			for (k = 1; k <= cnt; k++) {
				x = order[k]
				if ((x in BI) || (x in made)) continue
				if ((x in decl) && D != D2 && decl[x] == "--blob=" x ":@" D2 "/" x ".bin" && isfile(D "/" x ".bin")) { drop[decl[x]] = 1; delete decl[x] }
				if (x in decl) continue
				f = ""
				if (x ~ /^ext_/) { if (isfile(D "/" x ".bin")) f = D "/" x ".bin"; else if (isfile(D2 "/" x ".bin")) f = D2 "/" x ".bin" }
				else if (isfile(FK "/" x ".bin")) f = FK "/" x ".bin"
				else if (isfile(D "/ext_" x ".bin")) f = D "/ext_" x ".bin"
				else if (isfile(D2 "/ext_" x ".bin")) f = D2 "/ext_" x ".bin"
				if (f != "") add = add (add == "" ? "" : " ") "--blob=" x ":@" f
			}
			for (x in decl) if (!(x in used) && (x ~ /^ext_/ || decl[x] == "--blob=" x ":@" FK "/" x ".bin" || decl[x] == "--blob=" x ":@" D "/ext_" x ".bin" || decl[x] == "--blob=" x ":@" D2 "/ext_" x ".bin")) drop[decl[x]] = 1
			if (add != "") print add
			for (i = 1; i <= NR; i++) {
				if (line[i] !~ /--blob=|--lua-init=/) { print line[i]; continue }
				n = split(line[i], w, /[[:blank:]]+/)
				s = ""; ch = 0
				for (j = 1; j <= n; j++) {
					t = w[j]
					if (t == "") continue
					if ((t in drop) || t ~ /^--lua-init=@.*\/z2l\.lua$/) { ch = 1; continue }
					s = s (s == "" ? "" : " ") t
				}
				if (!ch) print line[i]
				else if (s != "") print s
			}
		}'
}

strat_fix()
{
	awk -v K="${1:-0}" -v Q="'" '
		BEGIN {
			ID = "[A-Za-z_][A-Za-z0-9_]*"; MODS = Q "[A-Za-z0-9_,.-]*" Q
			REI = "^" ID "=tls_mod\\(" ID "," MODS "\\)$"
			REX = "^desync\\." ID "=tls_mod\\(" ID "," MODS "(,desync\\.reasm_data)?\\)$"
		}
		function tm(v,    r) {
			r = substr(v, index(v, "(") + 1)
			TB = substr(r, 1, index(r, ",") - 1)
			r = substr(r, index(r, Q) + 1)
			TM = substr(r, 1, index(r, Q) - 1)
		}
		function fix(s,    n, w, i, j, m, a, t, v, N, nw, out, put, use, key, c, x) {
			n = split(s, w, " ")
			split("", ren); split("", gen)
			for (i = 1; i <= n; i++) {
				if (w[i] !~ /^--lua-init=/) continue
				v = substr(w[i], 12)
				if (v !~ REI) continue
				N = substr(v, 1, index(v, "=") - 1); tm(v)
				nw = "z2l_" N "_" TM; gsub(/[^A-Za-z0-9_]/, "_", nw)
				ren[N] = nw
				gen[N] = "--lua-desync=z2l_tls_mod:blob=" TB ":mods=" TM ":to=" nw
				w[i] = ""
			}
			out = ""; split("", put)
			for (i = 1; i <= n; i++) {
				t = w[i]
				if (t == "") continue
				if (t ~ /^--payload=/) { split("", put); out = out " " t; continue }
				split("", use)
				if (t ~ /^--lua-desync=luaexec:code=/ && (v = substr(t, 27)) ~ REX) {
					tm(v)
					x = substr(v, 8); x = substr(x, 1, index(x, "=") - 1)
					if (TB in ren) { use[TB] = 1; TB = ren[TB] }
					t = "--lua-desync=z2l_tls_mod:blob=" TB ":mods=" TM ":to=" x (v ~ /,desync\.reasm_data\)$/ ? ":reasm" : "")
				} else if (t ~ /^--lua-desync=/) {
					m = split(substr(t, 14), a, ":")
					t = "--lua-desync=" a[1]
					for (j = 2; j <= m; j++) {
						c = index(a[j], "=")
						if (c) {
							key = substr(a[j], 1, c - 1); v = substr(a[j], c + 1)
							if (key ~ /^(blob|pattern|seqovl_pattern|fallback)$/ && (v in ren)) { use[v] = 1; v = ren[v] }
							else if (v ~ /^-#/ && (substr(v, 3) in ren)) { use[substr(v, 3)] = 1; v = "-#" ren[substr(v, 3)] }
							else if (v ~ /^[#%]/ && (substr(v, 2) in ren)) { use[substr(v, 2)] = 1; v = substr(v, 1, 1) ren[substr(v, 2)] }
							a[j] = key "=" v
						}
						t = t ":" a[j]
					}
				}
				for (N in use) if (!(N in put)) { out = out " " gen[N]; put[N] = 1 }
				out = out " " t
			}
			return substr(out, 2)
		}
		{
			pre = ""; s = $0
			for (k = 0; k < K + 0; k++) { c = index(s, "|"); if (!c) break; pre = pre substr(s, 1, c); s = substr(s, c + 1) }
			if (k < K + 0 || s !~ /--lua-init=|--lua-desync=luaexec:/) { print; next }
			print pre fix(s)
		}'
}

opt_format()
{
	opt_fold | awk "$OPT_AWK"'END { opt_parse(OPT_TEXT); opt_print() }'
}

ports_from_opt()
{
	opt_fold | awk -v P="$1" "$OPT_AWK"'
		function addports(v,    a, m, i) {
			if (v == "*" || v == "") { all = 1; return }
			m = split(v, a, ",")
			for (i = 1; i <= m; i++) if (a[i] != "") { gsub(/:/, "-", a[i]); seen[a[i]] = 1 }
		}
		function profile(p,    t, m, i, tcp, udp, has) {
			if (p == "") return
			m = split(p, t, " "); tcp = udp = ""; has = 0
			for (i = 1; i <= m; i++) {
				if (t[i] ~ /^--filter-tcp=/) { tcp = substr(t[i], 14); has = 1 }
				if (t[i] ~ /^--filter-udp=/) { udp = substr(t[i], 14); has = 1 }
			}
			if (!has) { all = 1; return }          # no L4 filter: every port of both
			if (P == "tcp" && tcp != "") addports(tcp)
			if (P == "udp" && udp != "") addports(udp)
		}
		END {
			opt_parse(OPT_TEXT)
			for (k = 1; k <= NP; k++) profile(PROF[k])
			if (all) { print "*"; exit }
			for (k in seen) { split(k, b, "-"); printf "%010d %s\n", b[1], k }
		}' | sort | awk '$0 == "*" { print; exit } { s = s (s == "" ? "" : ",") $2 } END { if (s != "") print s }'
}

keepalive_from_opt()
{
	opt_fold | awk -v P="$1" -v L="${2:-20}" "$OPT_AWK"'
		function past(r,    a, k) {
			if (r == "a") return 1
			if (r ~ /-$/) return 1
			if (match(r, /n[0-9]+$/)) { k = substr(r, RSTART + 1) + 0; return k > L + 0 }
			return 0
		}
		function profile(p,    t, m, i, tcp, udp, pay, l7, need, h, ports, a, c) {
			if (p == "") return
			m = split(p, t, " "); tcp = udp = pay = l7 = ""; need = 0
			for (i = 1; i <= m; i++) {
				if (t[i] ~ /^--filter-tcp=/) tcp = substr(t[i], 14)
				else if (t[i] ~ /^--filter-udp=/) udp = substr(t[i], 14)
				else if (t[i] ~ /^--filter-l7=/) l7 = substr(t[i], 13)
				else if (t[i] ~ /^--payload=/) pay = pay "," substr(t[i], 11)
				else if (t[i] ~ /^--out-range=/ && past(substr(t[i], 13))) need = 1
			}
			ports = (P == "tcp") ? tcp : udp
			if (ports == "" || ports == "*") return
			h = (P == "tcp" && (pay ~ /,http(_req)?(,|$)/ || l7 ~ /(^|,)http(,|$)/ || (pay == "" && ("," ports ",") ~ /,80,/)))
			if (!need && !h) return
			c = split(ports, a, ",")
			for (i = 1; i <= c; i++) if (a[i] != "" && (need || a[i] != "443")) { gsub(/:/, "-", a[i]); seen[a[i]] = 1 }
		}
		END {
			opt_parse(OPT_TEXT)
			for (k = 1; k <= NP; k++) profile(PROF[k])
			for (k in seen) { split(k, b, "-"); printf "%010d %s\n", b[1], k }
		}' | sort | awk '{ s = s (s == "" ? "" : ",") $2 } END { if (s != "") print s }'
}

param_manual()
{
	case " $( uci -q get $ZAPRET_CFG_SEC.NFQWS2_MANUAL ) " in *" $1 "*) return 0 ;; esac
	case "$1" in
		NFQWS2_PORTS_*) [ "$( uci -q get $ZAPRET_CFG_SEC.NFQWS2_PORTS_SYNC )" = 0 ] && return 0 ;;
	esac
	return 1
}

pkt_from_opt()
{
	opt_fold | awk -v AH="$1" "$OPT_AWK"'
		function bound(r,    k) {
			if (!match(r, /[nd][0-9]+$/)) return 0
			k = substr(r, RSTART + 1) + 0
			if (substr(r, RSTART, 1) == "d") k += 3
			return (k > 200) ? 0 : k
		}
		END {
			opt_parse(OPT_TEXT)
			to = 20; ti = 3; uo = 5; ui = 3
			if (AH + 0) ti = 10
			for (k = 1; k <= NP; k++) {
				m = split(PROF[k], t, " "); tcp = udp = 0; o = i = hasin = 0
				for (j = 1; j <= m; j++) {
					if (t[j] ~ /^--filter-tcp=/) tcp = 1
					else if (t[j] ~ /^--filter-udp=/) udp = 1
					else if (t[j] ~ /^--out-range=/) { b = bound(substr(t[j], 13)); if (b > o) o = b }
					else if (t[j] ~ /^--in-range=/ && t[j] != "--in-range=x") { hasin = 1; b = bound(substr(t[j], 12)); if (b > i) i = b }
				}
				if (!tcp && !udp) tcp = udp = 1
				if (tcp) { if (o > to) to = o; if (hasin && ti < 10) ti = 10; if (i > ti) ti = i }
				if (udp) { if (o > uo) uo = o; if (i > ui) ui = i }
			}
			print to, ti, uo, ui
		}'
}

marks_free()
{
	local used=0 v c d= p= fm
	for v in $( { ${MARKS_NFT:-nft list ruleset} 2>/dev/null | awk '/^table / { skip = ($3 ~ /^(zapret|blockcheck)/) } !skip && /mark set/' | grep -oE '(set|xor|or|[|^])[[:space:]]+0x[0-9a-fA-F]{1,8}'
			${MARKS_IPRULE:-ip rule show} 2>/dev/null | grep -oE 'fwmark 0x[0-9a-fA-F]{1,8}'; } | grep -oE '0x[0-9a-fA-F]+' | sort -u ); do
		[ $(( v )) = $(( 0xffffffff )) ] && continue
		used=$(( used | v ))
	done
	fm=$( uci -q get $ZAPRET_CFG_SEC.FILTER_MARK | tr -d ' \t' ); fm=${fm%%/*}
	case "$fm" in 0x*) used=$(( used | fm )) ;; esac
	# Keep a manually pinned bit out of the automatic partner's pool.
	local fixed_d= fixed_p= name
	for name in DESYNC_MARK DESYNC_MARK_POSTNAT; do
		param_manual "$name" || continue
		v=$(uci -q get "$ZAPRET_CFG_SEC.$name")
		echo "$v" | grep -Eq '^0x[0-9a-fA-F]{1,8}$' || continue
		if [ "$name" = DESYNC_MARK ]; then fixed_d=$v; else fixed_p=$v; fi
		used=$((used | v))
	done
	for c in 0x40000000 0x80000000 0x10000000 0x20000000; do
		[ $(( used & c )) = 0 ] && { d=$c; break; }
	done
	[ -z "$fixed_d" ] || d=$fixed_d
	[ -n "$d" ] || return 1
	for c in 0x20000000 0x10000000 0x80000000 0x40000000; do
		[ "$c" = "$d" ] && continue
		[ $(( used & c )) = 0 ] && { p=$c; break; }
	done
	[ -z "$fixed_p" ] || p=$fixed_p
	[ -n "$p" ] && [ $(( d & p )) = 0 ] || return 1
	[ -n "$fixed_d" ] || [ $(( d & used )) = 0 ] || return 1
	[ -n "$fixed_p" ] || [ $(( p & used )) = 0 ] || return 1
	echo "$d $p"
}

nfq_auto_values()
{
	local ah=0
	[ "$( uci -q get $ZAPRET_CFG_SEC.MODE_FILTER )" = autohostlist ] && ah=1
	set -- $( uci -q get $ZAPRET_CFG_SEC.NFQWS2_OPT | pkt_from_opt $ah ) $( marks_free )
	echo "NFQWS2_TCP_PKT_OUT=${1:-20}"
	echo "NFQWS2_TCP_PKT_IN=${2:-3}"
	echo "NFQWS2_UDP_PKT_OUT=${3:-5}"
	echo "NFQWS2_UDP_PKT_IN=${4:-3}"
	if [ -n "$5" ] && [ -n "$6" ]; then
		echo "DESYNC_MARK=$5"
		echo "DESYNC_MARK_POSTNAT=$6"
	else
		zap_log "No free pair of packet marks. Keeping existing values." >&2
	fi
}

sync_auto_params()
{
	local kv k v cur changed=0
	for kv in $( nfq_auto_values ); do
		k=${kv%%=*}; v=${kv#*=}
		param_manual $k && continue
		cur=$( uci -q get $ZAPRET_CFG_SEC.$k )
		[ "$cur" = "$v" ] && continue
		uci set $ZAPRET_CFG_SEC.$k="$v"
		zap_log "automatic $k: ${cur:--} -> $v"
		changed=1
	done
	[ $changed = 1 ] && uci commit $ZAPRET_CFG_NAME
	return 0
}

nfq_manual_migrate()
{
	local kv k v cur m=
	[ -n "$( uci -q get $ZAPRET_CFG_SEC.NFQWS2_MANUAL )" ] && return 0
	for kv in $( nfq_auto_values ); do
		k=${kv%%=*}; v=${kv#*=}
		cur=$( uci -q get $ZAPRET_CFG_SEC.$k )
		[ -n "$cur" ] && [ "$cur" != "$v" ] || continue
		[ "$1" = fresh ] && [ "$k=$cur" = NFQWS2_TCP_PKT_IN=10 ] && continue
		m="$m $k"
	done
	cur=$( uci -q get $ZAPRET_CFG_SEC.FILTER_MARK | tr -d ' \t' )
	[ -n "$cur" ] && m="$m FILTER_MARK"
	m=${m# }
	uci set $ZAPRET_CFG_SEC.NFQWS2_MANUAL="${m:-none}"
	uci commit $ZAPRET_CFG_NAME
	[ -n "$m" ] && zap_log "kept as set by hand: $m"
	return 0
}

sync_ports_from_opt()
{
	local opt p v cur k lim changed=0
	opt=$( uci -q get $ZAPRET_CFG_SEC.NFQWS2_OPT ) || return 0
	for p in tcp udp; do
		param_manual $( [ $p = tcp ] && echo NFQWS2_PORTS_TCP || echo NFQWS2_PORTS_UDP ) && continue
		v=$( printf '%s\n' "$opt" | ports_from_opt $p )
		[ -z "$v" ] || [ "$v" = "*" ] && continue
		echo "$v" | grep -qE '^[0-9][0-9,-]*$' || continue
		if [ $p = tcp ]; then cur=$( uci -q get $ZAPRET_CFG_SEC.NFQWS2_PORTS_TCP ); else cur=$( uci -q get $ZAPRET_CFG_SEC.NFQWS2_PORTS_UDP ); fi
		[ "$cur" = "$v" ] && continue
		if [ $p = tcp ]; then uci set $ZAPRET_CFG_SEC.NFQWS2_PORTS_TCP="$v"; else uci set $ZAPRET_CFG_SEC.NFQWS2_PORTS_UDP="$v"; fi
		zap_log "ports synced from NFQWS2_OPT: $p $cur -> $v"
		changed=1
	done
	for p in tcp udp; do
		if [ $p = tcp ]; then k=NFQWS2_PORTS_TCP_KEEPALIVE; lim=$( cfg_file_get_param "$ZAPRET_CONFIG" NFQWS2_TCP_PKT_OUT 2>/dev/null )
		else k=NFQWS2_PORTS_UDP_KEEPALIVE; lim=$( cfg_file_get_param "$ZAPRET_CONFIG" NFQWS2_UDP_PKT_OUT 2>/dev/null ); fi
		param_manual $k && continue
		lim=$( uci -q get $ZAPRET_CFG_SEC.$( [ $p = tcp ] && echo NFQWS2_TCP_PKT_OUT || echo NFQWS2_UDP_PKT_OUT ) || echo "$lim" )
		case "$lim" in ''|*[!0-9]*) lim=$( [ $p = tcp ] && echo 20 || echo 5 ) ;; esac
		v=$( printf '%s\n' "$opt" | keepalive_from_opt $p "$lim" ); [ -n "$v" ] || v=0
		echo "$v" | grep -qE '^[0-9][0-9,-]*$' || continue
		cur=$( uci -q get $ZAPRET_CFG_SEC.$k )
		[ "$cur" = "$v" ] && continue
		uci set $ZAPRET_CFG_SEC.$k="$v"
		cur=$( printf '%s' "$cur" | tr -d '[:space:]' )
		[ "${cur:-0}" = "$v" ] || zap_log "every-packet ports (keepalive) from NFQWS2_OPT: $p ${cur:-0} -> $v"
		changed=1
	done
	[ $changed = 1 ] && uci commit $ZAPRET_CFG_NAME
	return 0
}
