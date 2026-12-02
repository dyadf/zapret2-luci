#!/bin/sh

EXE_DIR=$(cd "$(dirname "$0")" 2>/dev/null || exit 1; pwd)
[ -f "$EXE_DIR/comfunc.sh" ] || { echo "ERROR: file $EXE_DIR/comfunc.sh not found!"; exit 1; }
. $EXE_DIR/comfunc.sh

GVC_TABLE=zapret2_luci_gv
GVC_LUA="$CATALOG_EXT_DIR/lua/z2k-preflight.lua"
GVC_DIR="$CATALOG_EXT_DIR/gv"
GVC_LIB=/proc/sys/net/netfilter/nf_conntrack_tcp_be_liberal
keep_lua=

opt=$( uci -q get $ZAPRET_CFG_SEC.NFQWS2_OPT )
if printf '%s\n' "$opt" | grep -q -- '--lua-desync=z2k_preflight'; then
	f=/tmp/zapret2.d/opt.gvclean.$$
	printf '%s\n' "$opt" | opt_fold | awk "$OPT_AWK"'
	END {
		opt_parse(OPT_TEXT)
		g = ""
		n = split(GLOB, w, " ")
		for (i = 1; i <= n; i++) {
			if (w[i] ~ /--lua-init=@[^ ]*z2k-preflight\.lua/ || w[i] ~ /^--ipcache-hostname/ || w[i] ~ /^--ipcache-lifetime/) continue
			g = g (g == "" ? "" : " ") w[i]
		}
		cnt = 0
		for (k = 1; k <= NP; k++) {
			if (PROF[k] ~ /--lua-desync=z2k_preflight/) continue
			if (PROF[k] == "") continue
			keepP[++cnt] = PROF[k]; keepS[cnt] = SEP[k]
		}
		if (g != "") print g "\n"
		for (i = 1; i <= cnt; i++) {
			sep = (i < cnt) ? (keepS[i] != "" ? keepS[i] : "--new") : ""
			print keepP[i] (sep != "" ? " " sep : "")
			if (i < cnt) print ""
		}
	}' > $f
	echo "removing the googlevideo preflight profiles from NFQWS2_OPT"
	if [ -s $f ] && "$EXE_DIR/safe-apply.sh" opt $f; then
		zap_log "gv-cleanup: googlevideo preflight profiles removed from NFQWS2_OPT"
	else
		echo "WARNING: NFQWS2_OPT without the preflight profiles was not applied - remove them on the Settings page"
		keep_lua=1
	fi
	rm -f $f
fi

nft delete table inet $GVC_TABLE 2>/dev/null && echo "nft table $GVC_TABLE removed"

changed=0
for d in $( sed -n 's/^[[:space:]]*conf-dir=\([^,]*\).*/\1/p' /tmp/etc/dnsmasq.conf.* 2>/dev/null ) /tmp/dnsmasq.d /etc/dnsmasq.d; do
	[ -f "$d/zapret2-gv.conf" ] && { rm -f "$d/zapret2-gv.conf"; changed=1; }
done
if [ $changed = 1 ]; then
	echo "dnsmasq drop-in zapret2-gv.conf removed, dnsmasq restarted"
	/etc/init.d/dnsmasq restart >/dev/null 2>&1
fi

if [ -f /tmp/zapret2.d/gv.liberal ]; then
	if [ "$( cfg_file_get_param "$ZAPRET_CONFIG" MODE_FILTER 2>/dev/null )" != autohostlist ] && [ -w $GVC_LIB ]; then
		cat /tmp/zapret2.d/gv.liberal > $GVC_LIB 2>/dev/null && echo "conntrack liberal TCP tracking put back to $( cat $GVC_LIB )"
	fi
fi
rm -f /tmp/zapret2.d/gv.* 2>/dev/null

if uci -q get $ZAPRET_CFG_SEC.GV_NOQUIC >/dev/null; then
	uci -q delete $ZAPRET_CFG_SEC.GV_NOQUIC && uci commit $ZAPRET_CFG_NAME
fi
if [ -z "$keep_lua" ]; then
	rm -f "$GVC_LUA"
	rm -rf "$GVC_DIR"
fi
exit 0
