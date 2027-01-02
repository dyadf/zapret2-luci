#!/bin/sh
PM=$1
PKG=/tmp/pkg/luci-app-zapret2
LUCI=/usr/libexec/zapret2-luci
PASS=0
T0=$(date +%s)
FAIL=0
STUB_IP=${STUB_IP:-127.0.0.1}
STUB_SILENT=${STUB_SILENT:-127.0.0.8}
STUB_NEAR=${STUB_NEAR:-127.0.0.9}
STUB_HARD=${STUB_HARD:-127.0.1.9}
ZAPRET2_GH_API=http://127.0.0.1:8099
ZAPRET2_GH_RAW=http://127.0.0.1:8099/raw
upd_test() { mkdir -p /etc/zapret2-luci; printf '%s\n' "GH_API=$ZAPRET2_GH_API" "GH_RAW=$ZAPRET2_GH_RAW" > /etc/zapret2-luci/update.test; }
upd_test
z2env() { Z2_ENV=$(cat /etc/zapret2-luci/.envtoken 2>/dev/null); export Z2_ENV; }

ok()   { PASS=$((PASS+1)); echo "  [PASS] $1"; }
bad()  { FAIL=$((FAIL+1)); echo "  [FAIL] $1"; }
LASTC=$(date +%s)
at_fake() { printf 'sleep 900\n' > /tmp/autotune.sh; ( sh /tmp/autotune.sh > /dev/null 2>&1 & echo $! > /tmp/zapret2.d/autotune.pid ); }
at_unfake() { _p=$(cat /tmp/zapret2.d/autotune.pid 2>/dev/null); [ -n "$_p" ] && kill $(pgrep -P $_p) $_p 2>/dev/null; rm -f /tmp/zapret2.d/autotune.pid; }
check(){ _n=$(date +%s); [ $(( _n - LASTC )) -gt 10 ] && echo "    (slow: +$(( _n - LASTC ))s before this check)"; if ( eval "$2" ) >/dev/null 2>&1; then ok "$1"; else bad "$1"; fi; LASTC=$(date +%s); }

pm_add() { if [ "$PM" = apk ]; then apk add --no-network --allow-untrusted "$@"; else opkg install "$@"; fi; }
pm_del() { if [ "$PM" = apk ]; then apk del "$@"; else opkg remove "$@"; fi; }
if [ "$PM" = apk ]; then
	FULL=$(ls $PKG-[0-9]*.apk); LITE=$(ls $PKG-lite-[0-9]*.apk); TOOLS=$(ls $PKG-tools-[0-9]*.apk)
else
	FULL=$(ls ${PKG}_[0-9]*_all.ipk); LITE=$(ls ${PKG}-lite_*_all.ipk); TOOLS=$(ls ${PKG}-tools_*_all.ipk)
fi
cfgsum() { md5sum /opt/zapret2/config | cut -d' ' -f1; }
AT=$LUCI/autotune.sh
CD=/opt/zapret2/init.d/openwrt/custom.d
BC=$LUCI/blockcheck.sh
export BLOCKCHECK_PRE=0
GL=/opt/zapret2/ipset/zapret-hosts-google.txt
CAT=/usr/share/zapret2-luci/strategies.txt
HX=$LUCI/hostlist-ext.sh
DG=$LUCI/diag.sh
DV=$LUCI/devices.sh
H3=/tmp/h3w.sh
cat > /tmp/h3w.sh <<'H3WEOF'
#!/bin/sh
mkdir -p /etc/zapret2-luci; F=/etc/zapret2-luci/curlh3.test
: > $F.new
for v in API XZDEC_DIR XZDEC_BIN UNXZ PKG_ADD; do
	eval "s=\${CURL_H3_$v+set}; x=\$CURL_H3_$v"
	if [ -n "$s" ]; then printf 'H3_%s="%s"\n' $v "$x" >> $F.new
	elif [ "$1" = status ] && [ -f $F ]; then grep "^H3_$v=" $F >> $F.new; fi
done
mv -f $F.new $F
exec /usr/libexec/zapret2-luci/curl-h3.sh "$@"
H3WEOF
chmod 755 /tmp/h3w.sh
SU=$LUCI/selfupdate.sh
SUBRK=
su_as() { _v=$1; shift; printf '%s\n' "SU_API=http://127.0.0.1:8099/self/$_v" "SU_DL=http://127.0.0.1:8099/self/$_v/dl" "SU_PUB=${SUPUB-/tmp/su-test.pub}" "SU_BREAK=$SUBRK" > /etc/zapret2-luci/selfupdate.test; $SU "$@"; }
su_inst() { $SU status | sed -n 's/^inst|\([^|]*\)|.*/\1/p'; }
su_line() { $SU status | grep "^$1|"; }
fx_env() { export AUTOTUNE_TMO=3 AUTOTUNE_TMO_CDN=5 AUTOTUNE_TMO_SCAN=2 AUTOTUNE_INIT=1 AUTOTUNE_STALL=1; }
ATOPT='--name=google_tls --filter-tcp=443 --filter-l7=tls --hostlist=/opt/zapret2/ipset/zapret-hosts-google.txt --payload=tls_client_hello --lua-desync=multidisorder:pos=1,midsld --new
--filter-tcp=443 --filter-l7=tls --hostlist-exclude=/opt/zapret2/ipset/zapret-hosts-user-exclude.txt --payload=tls_client_hello --lua-desync=fakedsplit:pos=midsld:tcp_md5 --new
--name=quic --filter-udp=443 --filter-l7=quic --payload=quic_initial --lua-desync=fake:blob=fake_default_quic:repeats=6 --new
--name=discord_tls --filter-tcp=2053,8443 --hostlist-domains=discord.media --payload=tls_client_hello --lua-desync=multisplit'
fx_at()
{
	export AUTOTUNE_1620_HOSTS=
	export AUTOTUNE_CONFIRM=3
	export AUTOTUNE_DNS=0
	export AUTOTUNE_HARDMIX=0 AUTOTUNE_DRIFT=0
	export AUTOTUNE_PRE=0
	export AUTOTUNE_FAMILY=0
	if [ "$(uci -q get zapret2.config.NFQWS2_OPT)" != "$ATOPT" ]; then
		uci set zapret2.config.NFQWS2_OPT="$ATOPT"; uci commit zapret2
		$LUCI/safe-apply.sh apply 0 sync >/dev/null 2>&1
	fi
	printf '%s\n' 'tls|--payload=tls_client_hello --lua-desync=multisplit:pos=2' 'tls|--payload=tls_client_hello --lua-desync=nosuchfunc' 'tls|--lua-desync=drop' > /tmp/at-bclist.txt
	grep -q 'at1.test' /etc/hosts || echo "$STUB_IP at1.test at2.test stall.test" >> /etc/hosts
}

sec_1()
{
echo "================ [t+$(( $(date +%s) - T0 ))s] 1. dependencies + package install ================"
echo "  installing Lite: $LITE"
pm_add $LITE; rc=$?
[ $rc = 0 ] && ok "Lite package installed (rc=0)" || bad "Lite package install rc=$rc"
check "Lite: service, settings, log viewer and the core helpers" "[ -f /www/luci-static/resources/view/zapret2/service.js ] && [ -f /www/luci-static/resources/view/zapret2/dmnlog.js ] && [ -x $LUCI/safe-apply.sh ] && [ -x $LUCI/check-opt.sh ]"
check "Lite: no strategy tools (pages, scripts, data, menu)" "[ ! -e $LUCI/autotune.sh ] && [ ! -e $LUCI/catalog.sh ] && [ ! -e /www/luci-static/resources/view/zapret2/atui.js ] && [ ! -e /usr/share/zapret2-luci ] && [ ! -e /usr/share/luci/menu.d/luci-app-zapret2-tools.json ] && ! grep -q tools /usr/share/luci/menu.d/luci-app-zapret2.json"
uci set zapret2.config.CATALOG_ENABLE=1; uci commit zapret2; $LUCI/sync_config.sh >/dev/null 2>&1
check "Lite: no bundled zapret2 (weak routers: nothing installed, nothing stored)" "[ ! -e /usr/share/zapret2-luci/bundle ] && [ ! -x /opt/zapret2/nfq2/nfqws2 ]"
check "Lite: no catalog cron task even when enabled (no catalog.sh)" "! grep -q zapret2-luci-catalogs /etc/crontabs/root 2>/dev/null"
uci set zapret2.config.CATALOG_ENABLE=0; uci commit zapret2; $LUCI/sync_config.sh >/dev/null 2>&1
echo "  installing the module: $TOOLS"
pm_add $TOOLS; rc=$?
[ $rc = 0 ] && ok "strategy tools module installed on Lite (rc=0)" || bad "module install rc=$rc"
check "Lite + module: the tools pages, scripts and menu" "[ -x $LUCI/autotune.sh ] && [ -x $LUCI/catalog.sh ] && [ -f /www/luci-static/resources/view/zapret2/atui.js ] && [ -f /usr/share/luci/menu.d/luci-app-zapret2-tools.json ] && [ -s /usr/share/zapret2-luci/catalog-ext.txt.gz ]"
check "the three packages have one version" "[ \"\$(basename $FULL | sed 's/^luci-app-zapret2[-_]//')\" = \"\$(basename $LITE | sed 's/^luci-app-zapret2-lite[-_]//')\" ] && [ \"\$(basename $LITE | sed 's/^luci-app-zapret2-lite[-_]//')\" = \"\$(basename $TOOLS | sed 's/^luci-app-zapret2-tools[-_]//')\" ]"
pm_add $FULL > /tmp/full-next.log 2>&1; rc=$?
check "Full refuses to go next to Lite + module (same files)" "[ $rc != 0 ] && [ -f /www/luci-static/resources/view/zapret2/atui.js ] && [ -x $LUCI/safe-apply.sh ]"
pm_del luci-app-zapret2-tools luci-app-zapret2-lite >/dev/null 2>&1; rc=$?
check "Lite + module removed, config kept" "[ $rc = 0 ] && [ ! -e $LUCI/safe-apply.sh ] && [ -f /etc/config/zapret2 ]"
check "Lite removed: its service that applies a committed change is gone and disabled" "[ ! -e /etc/init.d/zapret2-luci ] && ! ls /etc/rc.d/*zapret2-luci >/dev/null 2>&1"
echo "  installing Full: $FULL"
pm_add $FULL; rc=$?
[ $rc = 0 ] && ok "Full package installed (rc=0)" || bad "Full package install rc=$rc"
check "Full: the service that applies a committed change - enabled, a reload trigger on the config zapret2, apply auto" "[ -x /etc/init.d/zapret2-luci ] && [ -L /etc/rc.d/S99zapret2-luci ] && grep -q 'procd_add_reload_trigger zapret2 podkop\$' /etc/init.d/zapret2-luci && grep -q 'safe-apply.sh apply 0 auto' /etc/init.d/zapret2-luci"
VW=/www/luci-static/resources/view/zapret2
check "a stale browser copy heals itself: the package ships its build number for the page (core and tools equal), and the page knows every view file it has to fetch again" "grep -qx '[0-9][0-9]*' $VW/build.txt && cmp -s $VW/build.txt $VW/build-tools.txt && [ -z \"\$(for f in $VW/*.js $VW/*.css; do grep -q \"'\$(basename \$f)'\" $VW/tools.js || echo \$f; done)\" ]"
check "Full: the core and the strategy tools in one package" "[ -x $LUCI/safe-apply.sh ] && [ -x $LUCI/autotune.sh ] && [ -x $LUCI/catalog.sh ] && [ -f /www/luci-static/resources/view/zapret2/service.js ] && [ -f /www/luci-static/resources/view/zapret2/atui.js ] && [ -f /usr/share/luci/menu.d/luci-app-zapret2-tools.json ] && [ -s /usr/share/zapret2-luci/catalog-ext.txt.gz ]"
BV=$( ls /usr/share/zapret2-luci/bundle/zapret2-v*-openwrt-embedded.tar.gz 2>/dev/null | sed 's/.*zapret2-v//; s/-openwrt-embedded.*//' )
sed 's/^/    /' /tmp/zapret2.d/bundle-install.log 2>/dev/null | tail -n 6
check "Full: zapret2 $BV installed from the bundled release (no download), binaries verified" "[ -n \"$BV\" ] && [ -x /opt/zapret2/nfq2/nfqws2 ] && grep -q 'Local tarball' /tmp/zapret2.d/bundle-install.log && grep -q 'nfqws2: OK' /tmp/zapret2.d/bundle-install.log && grep -q '^RESULT: (+)' /tmp/zapret2.d/bundle-install.log && [ \"\$(cat /opt/zapret2/.zapret2-version)\" = \"$BV\" ]"
check "...with its init script and config, UCI in place" "[ -L /etc/init.d/zapret2 ] && [ -x /opt/zapret2/init.d/openwrt/zapret2 ] && [ -s /opt/zapret2/config ] && uci -q get zapret2.config.MODE_FILTER | grep -q ."
check "...and the strategy zapret2 runs is in UCI (from config.default)" "uci -q get zapret2.config.NFQWS2_OPT | grep -q -- '--filter-tcp=443' && [ \"\$(uci -q get zapret2.config.NFQWS2_OPT | tr -d ' \t\n')\" = \"\$(. /opt/zapret2/config; echo \"\$NFQWS2_OPT\" | tr -d ' \t\n')\" ]"
mv /opt/zapret2/ipset /tmp/ipset.keep; rm -rf /opt/zapret2 /opt/zapret2.prev.tar.gz /etc/init.d/zapret2 /etc/rc.d/*zapret2 /etc/hotplug.d/iface/??-zapret2
mkdir -p /opt/zapret2/init.d/openwrt/custom.d; mv /tmp/ipset.keep /opt/zapret2/ipset
}

sec_2()
{
echo
echo "================ [t+$(( $(date +%s) - T0 ))s] 2. installed files ================"
for f in comfunc.sh def-cfg.sh renew-cfg.sh restore-def-cfg.sh script-exec.sh \
         sync_config.sh update-pkg.sh autoupdate.sh check-opt.sh safe-apply.sh \
         diag.sh blockcheck.sh customd.sh status-info.sh autotune.sh hostlist-ext.sh curl-h3.sh encrypted-dns.sh dns-monitor.sh gl-dns.sh; do
	check "$LUCI/$f executable" "[ -x $LUCI/$f ]"
done
check "encrypted DNS module exposes DoH and DoT package status" "$LUCI/encrypted-dns.sh status | grep -q '^https-dns-proxy|missing$' && $LUCI/encrypted-dns.sh status | grep -q '^stubby|missing$'"
check "encrypted DNS auto-selection uses packaged resolvers and validates DoH responses without optional binary tools" "[ -s /usr/share/zapret2-luci/dns-resolvers.tsv ] && grep -qF 'doh|Cloudflare|cloudflare-dns.com|1.1.1.1|/dns-query' /usr/share/zapret2-luci/dns-resolvers.tsv && grep -qF 'doh|Google|dns.google|8.8.8.8|/dns-query' /usr/share/zapret2-luci/dns-resolvers.tsv && grep -qF 'dot|Quad9|dns.quad9.net|9.9.9.9|' /usr/share/zapret2-luci/dns-resolvers.tsv && grep -qF 'application/dns-message' $LUCI/dns-monitor.sh && grep -qF -- '--data-binary' $LUCI/dns-monitor.sh && grep -qF '%{http_code}|%{content_type}' $LUCI/dns-monitor.sh && ! grep -qF 'od -An' $LUCI/dns-monitor.sh && grep -qF 'restore_state' $LUCI/encrypted-dns.sh && ! $LUCI/encrypted-dns.sh setup invalid >/dev/null 2>&1"
mkdir -p /tmp/encrypted-dns-test/bin
cat > /tmp/encrypted-dns-test/bin/nslookup <<'DNSLOOKUPEOF'
#!/bin/sh
echo "$1" >> /tmp/encrypted-dns-test/calls
[ "$1" != discord.com ] || [ ! -f /tmp/encrypted-dns-test/fail-discord ] || exit 1
printf 'Server: 127.0.0.1\nName: %s\nAddress: 192.0.2.1\n' "$1"
DNSLOOKUPEOF
cat > /tmp/encrypted-dns-test/bin/sleep <<'SLEEPEOF'
#!/bin/sh
exit 0
SLEEPEOF
chmod 755 /tmp/encrypted-dns-test/bin/nslookup /tmp/encrypted-dns-test/bin/sleep
awk '/^case / { exit } { print }' $LUCI/encrypted-dns.sh | sed "s@^EXE_DIR=.*@EXE_DIR=$LUCI@" > /tmp/encrypted-dns-test/functions.sh
cat > /tmp/encrypted-dns-test/restore.sh <<'DNSRESTORE'
#!/bin/sh
set -e
. /tmp/encrypted-dns-test/functions.sh
BASE=/tmp/encrypted-dns-test/base
TMP=/tmp/encrypted-dns-test/run
restore=/tmp/encrypted-dns-test/restore
mkdir -p "$BASE.original" "$TMP.uci/deltas" "$restore"
printf "config dnsmasq\\n list server '127.0.0.1#5053'\\n list server '127.0.0.1#5054'\\n option noresolv '1'\\n" > "$BASE.original/dhcp"
original_dhcp
test "$(uci -c "$restore" get "$DNSMASQ.server")" = '127.0.0.1#5053 127.0.0.1#5054'
test "$(uci -c "$restore" get "$DNSMASQ.noresolv")" = 1
DNSRESTORE
check "encrypted DNS restores original upstreams from isolated UCI snapshot" "sh /tmp/encrypted-dns-test/restore.sh"
check "encrypted DNS validates DNS answers for bypass domains and rejects a resolver missing one" "PATH=/tmp/encrypted-dns-test/bin:\$PATH; . /tmp/encrypted-dns-test/functions.sh; verify_dns && grep -qx example.com /tmp/encrypted-dns-test/calls && grep -qx youtube.com /tmp/encrypted-dns-test/calls && grep -qx discord.com /tmp/encrypted-dns-test/calls && grep -qx t.me /tmp/encrypted-dns-test/calls && touch /tmp/encrypted-dns-test/fail-discord && : > /tmp/encrypted-dns-test/calls && ! verify_dns && [ \$(grep -c '^discord.com$' /tmp/encrypted-dns-test/calls) = 3 ]"
check "uci-defaults script shipped or already consumed" \
      "[ -f /etc/uci-defaults/99-luci-app-zapret2 ] || [ -f /etc/config/zapret2 ]"
check "LuCI views installed" "[ -f /www/luci-static/resources/view/zapret2/service.js ]"
check "the menu entry opens its first page: Lite mode where the strategy tools are installed, Service otherwise" "[ \"\$(jsonfilter -i /usr/share/luci/menu.d/luci-app-zapret2.json -e '@[\"admin/services/zapret2\"].action.type')\" = firstchild ] && [ \"\$(jsonfilter -i /usr/share/luci/menu.d/luci-app-zapret2.json -e '@[\"admin/services/zapret2/service\"].order')\" = 10 ]"
check "new views installed" "[ -f /www/luci-static/resources/view/zapret2/diagnost.js ] && [ -f /www/luci-static/resources/view/zapret2/blockcheck.js ] && [ -f /www/luci-static/resources/view/zapret2/strategy.js ] && [ -f /www/luci-static/resources/view/zapret2/atui.js ]"
check "menu: the Strategy tools page (its tools are tabs, like Settings), YouTube, Telegram and Diagnostics next to it, Lite mode in front of Service" "[ \"\$(jsonfilter -i /usr/share/luci/menu.d/luci-app-zapret2-tools.json -e '@[\"admin/services/zapret2/tools\"].action.path')\" = zapret2/strategy ] && [ \"\$(jsonfilter -i /usr/share/luci/menu.d/luci-app-zapret2-tools.json -e '@[\"admin/services/zapret2/youtube\"].order')\" = 50 ] && [ \"\$(jsonfilter -i /usr/share/luci/menu.d/luci-app-zapret2-tools.json -e '@[\"admin/services/zapret2/diagnost\"].order')\" = 60 ] && [ \$(grep -c '\"admin/' /usr/share/luci/menu.d/luci-app-zapret2-tools.json) = 5 ] && [ \"\$(jsonfilter -i /usr/share/luci/menu.d/luci-app-zapret2-tools.json -e '@[\"admin/services/zapret2/lite\"].order')\" = 5 ]"
check "menu.d present" "[ -f /usr/share/luci/menu.d/luci-app-zapret2.json ]"
check "acl.d present"  "[ -f /usr/share/rpcd/acl.d/luci-app-zapret2.json ]"
check "menu.d is valid json" "jsonfilter -i /usr/share/luci/menu.d/luci-app-zapret2.json -e '@'"
check "acl.d is valid json"  "jsonfilter -i /usr/share/rpcd/acl.d/luci-app-zapret2.json -e '@'"
check "module menu and acl present, valid json" "jsonfilter -i /usr/share/luci/menu.d/luci-app-zapret2-tools.json -e '@' && jsonfilter -i /usr/share/rpcd/acl.d/luci-app-zapret2-tools.json -e '@'"
check "no CRLF in shell scripts" "! grep -qUr \$'\r' $LUCI/"
}

sec_3()
{
echo
echo "================ [t+$(( $(date +%s) - T0 ))s] 3. uci config created by uci-defaults ================"
check "/etc/config/zapret2 exists" "[ -f /etc/config/zapret2 ]"
echo "  --- uci show zapret2 (excerpt) ---"
uci show zapret2 2>/dev/null | head -12 | sed 's/^/    /'
echo "  --- option count: $(uci show zapret2 2>/dev/null | wc -l) ---"
check "MODE_FILTER set"       "[ -n \"\$(uci -q get zapret2.config.MODE_FILTER)\" ]"
check "AUTOUPDATE_ENABLE set" "[ -n \"\$(uci -q get zapret2.config.AUTOUPDATE_ENABLE)\" ]"
check "SAFE_APPLY_TIMEOUT default" "[ \"\$(uci -q get zapret2.config.SAFE_APPLY_TIMEOUT)\" = 60 ]"
uci -q delete zapret2.config.CATALOG_SRC
for s in z2k keenetic blockcheckw youtubediscord; do uci add_list zapret2.config.CATALOG_SRC=$s; done
uci commit zapret2
$LUCI/renew-cfg.sh >/dev/null 2>&1; $LUCI/renew-cfg.sh >/dev/null 2>&1; $LUCI/renew-cfg.sh >/dev/null 2>&1
check "a UCI list stays as it is over repeated merges" "[ \$(grep -c 'list CATALOG_SRC' /etc/config/zapret2) = 4 ] && [ \"\$(uci -q get zapret2.config.CATALOG_SRC)\" = 'z2k keenetic blockcheckw youtubediscord' ]"
awk '/list CATALOG_SRC/ { for (i = 0; i < 50; i++) print; next } { print }' /etc/config/zapret2 > /tmp/zc.big && cat /tmp/zc.big > /etc/config/zapret2
$LUCI/renew-cfg.sh >/dev/null 2>&1
check "a blown-up UCI list is repaired by the merge, order kept" "[ \$(grep -c 'list CATALOG_SRC' /etc/config/zapret2) = 4 ] && [ \"\$(uci -q get zapret2.config.CATALOG_SRC)\" = 'z2k keenetic blockcheckw youtubediscord' ]"
uci -q delete zapret2.config.CATALOG_SRC; uci commit zapret2
check "no config written while zapret2 is absent" "[ ! -s /opt/zapret2/config ]"
}

sec_4()
{
echo
echo "================ [t+$(( $(date +%s) - T0 ))s] 4. update check with real jshn + curl ================"
$LUCI/update-pkg.sh -c > /tmp/check.log 2>&1; rc=$?
sed 's/^/    /' /tmp/check.log
[ $rc = 0 ] && ok "update-pkg.sh -c rc=0" || bad "update-pkg.sh -c rc=$rc"
check "release tag parsed"  "grep -q '^Latest release tag: v' /tmp/check.log"
check "tarball url parsed"  "grep -q 'openwrt-embedded.tar.gz' /tmp/check.log"
check "RESULT line present" "grep -q '^RESULT: (' /tmp/check.log"
check "unknown version: only the release section" "grep -q '=========== changes in v' /tmp/check.log && ! grep -qx 'v0.1.0' /tmp/check.log"
}

sec_5()
{
echo
echo "================ [t+$(( $(date +%s) - T0 ))s] 5. install zapret2 from upstream ================"
$LUCI/update-pkg.sh -u @ > /tmp/inst.log 2>&1; rc=$?
sed 's/^/    /' /tmp/inst.log
[ $rc = 0 ] && ok "update-pkg.sh -u @ rc=0" || bad "update-pkg.sh -u @ rc=$rc"
check "RESULT (+)"            "grep -q '^RESULT: (+)' /tmp/inst.log"
check "checksums verified"    "grep -q 'nfqws2: OK' /tmp/inst.log"
check "nfqws2 installed"      "[ -x /opt/zapret2/nfq2/nfqws2 ]"
check "mdig installed"        "[ -x /opt/zapret2/mdig/mdig ]"
check "ip2net installed"      "[ -x /opt/zapret2/ip2net/ip2net ]"
check "binaries/ not kept"    "[ ! -d /opt/zapret2/binaries ]"
check "lua installed"         "ls /opt/zapret2/lua/zapret-lib.lua* >/dev/null 2>&1"
check "version marker"        "[ -s /opt/zapret2/.zapret2-version ]"
check "workdir cleaned"       "[ ! -d /tmp/zapret2.d/upd ]"
check "init script linked"    "[ -L /etc/init.d/zapret2 ] && [ \"\$(readlink /etc/init.d/zapret2)\" = /opt/zapret2/init.d/openwrt/zapret2 ]"
check "hotplug hook linked"   "[ -L /etc/hotplug.d/iface/90-zapret2 ]"
check "first install: no backup" "[ ! -f /opt/zapret2.prev.tar.gz ]"
echo "  --- nfqws2 --version ---"
/opt/zapret2/nfq2/nfqws2 --version 2>&1 | head -1 | sed 's/^/    /'
check "nfqws2 actually runs"  "/opt/zapret2/nfq2/nfqws2 --version"
echo "  installed version marker: $(cat /opt/zapret2/.zapret2-version 2>/dev/null)"
}

sec_6()
{
echo
echo "================ [t+$(( $(date +%s) - T0 ))s] 6. daemon log patch on the real init script ================"
check "init script present"   "[ -f /opt/zapret2/init.d/openwrt/zapret2 ]"
check "patch applied"         "grep -q DAEMON_LOG_FILE /opt/zapret2/init.d/openwrt/zapret2"
check "command line rewritten" "grep -q 'procd_set_param command \$DAEMON_PATH \$DAEMON_ARGS' /opt/zapret2/init.d/openwrt/zapret2"
check "patched init is valid sh" "sh -n /opt/zapret2/init.d/openwrt/zapret2"
}

sec_7()
{
echo
echo "================ [t+$(( $(date +%s) - T0 ))s] 7. config pipeline with real uci ================"
check "fresh install: UCI has the strategy zapret2 runs (config.default's), not an empty one" "[ -n \"\$(uci -q get zapret2.config.NFQWS2_OPT | tr -d ' \t\n')\" ] && [ \"\$(uci -q get zapret2.config.NFQWS2_OPT | tr -d ' \t\n')\" = \"\$(. /opt/zapret2/config; echo \"\$NFQWS2_OPT\" | tr -d ' \t\n')\" ]"
uci set zapret2.config.NFQWS2_PORTS_SYNC=0
uci set zapret2.config.MODE_FILTER=autohostlist
uci set zapret2.config.NFQWS2_PORTS_TCP=80,443,8080
uci set zapret2.config.DAEMON_LOG_ENABLE=1
uci set zapret2.config.DAEMON_LOG_SIZE_MAX=1500
uci commit zapret2
$LUCI/sync_config.sh; rc=$?
[ $rc = 0 ] && ok "sync_config.sh rc=0" || bad "sync_config.sh rc=$rc"
check "config is valid sh" "sh -n /opt/zapret2/config"
check "MODE_FILTER=autohostlist in the config" "( . /opt/zapret2/config; [ \"\$MODE_FILTER\" = autohostlist ] )"
check "NFQWS2_PORTS_TCP=80,443,8080 in the config (ports sync off)" "( . /opt/zapret2/config; [ \"\$NFQWS2_PORTS_TCP\" = 80,443,8080 ] )"
check "NFQWS2_OPT non-empty in the config" "( . /opt/zapret2/config; [ -n \"\$NFQWS2_OPT\" ] )"
uci -q delete zapret2.config.NFQWS2_PORTS_SYNC; uci commit zapret2
echo "  --- upstream comments preserved? ---"
grep -c '^#' /opt/zapret2/config | sed 's/^/    comment lines: /'
check "config seeded from config.default" "[ \$(grep -c '^#' /opt/zapret2/config) -gt 20 ]"
check "no od/hexdump warning in install log" "! grep -q 'not found' /tmp/inst.log"
}

sec_8()
{
echo
echo "================ [t+$(( $(date +%s) - T0 ))s] 8. reset to defaults with real uci batch ================"
cp /opt/zapret2/config /tmp/before-reset.conf
$LUCI/restore-def-cfg.sh "(reset_ipset)(set_mode_autohostlist)(sync)" "default" > /tmp/reset.log 2>&1; rc=$?
[ $rc = 0 ] && ok "restore-def-cfg.sh rc=0" || bad "restore-def-cfg.sh rc=$rc"
check "reset: the replaced config kept for Roll back" "! cmp -s /tmp/before-reset.conf /opt/zapret2/config && for h in /etc/zapret2-luci/history/*.conf; do cmp -s /tmp/before-reset.conf \$h && exit 0; done; exit 1"
check "MODE_FILTER=autohostlist" "[ \"\$(uci -q get zapret2.config.MODE_FILTER)\" = autohostlist ]"
check "preset written to uci"    "uci -q get zapret2.config.NFQWS2_OPT | grep -q 'Strategy__default'"
check "preset reached the config file" "grep -q 'Strategy__default' /opt/zapret2/config"
check "config still valid sh"    "sh -n /opt/zapret2/config"
echo "  --- NFQWS2_OPT in config (first 100 chars) ---"
grep '^NFQWS2_OPT=' /opt/zapret2/config | cut -c1-100 | sed 's/^/    /'
}

sec_9()
{
echo
echo "================ [t+$(( $(date +%s) - T0 ))s] 9. cron tasks ================"
uci set zapret2.config.AUTOUPDATE_ENABLE=1
uci set zapret2.config.AUTOUPDATE_SCHEDULE='30 4 * * 6'
uci set zapret2.config.DAEMON_LOG_ENABLE=1
uci set zapret2.config.DAEMON_LOG_SIZE_MAX=1500
uci commit zapret2
$LUCI/sync_config.sh >/dev/null 2>&1
check "autoupdate cron added"  "grep -q zapret2-luci-autoupdate /etc/crontabs/root"
check "daemon log cron added"  "grep -q 'zapret2+\*.log' /etc/crontabs/root"
echo "  --- crontab ---"; sed 's/^/    /' /etc/crontabs/root 2>/dev/null
uci set zapret2.config.AUTOUPDATE_ENABLE=0
uci set zapret2.config.DAEMON_LOG_ENABLE=0
uci commit zapret2
$LUCI/sync_config.sh >/dev/null 2>&1
check "autoupdate cron removed" "! grep -q zapret2-luci-autoupdate /etc/crontabs/root"
$LUCI/autoupdate.sh on > /tmp/au1.log 2>&1; AU1=$(grep -c zapret2-luci-autoupdate /etc/crontabs/root); $LUCI/autoupdate.sh status > /tmp/au2.log 2>&1
$LUCI/autoupdate.sh off > /tmp/au3.log 2>&1
echo "    on: $(cat /tmp/au1.log) ($AU1 cron lines), status: $(cat /tmp/au2.log), off: $(cat /tmp/au3.log)"
check "the zapret2 auto update switch of the Service page: on = the option and the cron line (a weekly schedule shows no time of day), off = both gone" "grep -q '^auto|on|$' /tmp/au1.log && [ $AU1 = 1 ] && grep -q '^auto|on|$' /tmp/au2.log && grep -q '^auto|off|$' /tmp/au3.log && ! grep -q zapret2-luci-autoupdate /etc/crontabs/root && [ \"\$(uci -q get zapret2.config.AUTOUPDATE_ENABLE)\" = 0 ]"
check "daemon log cron removed" "! grep -q 'zapret2+\*.log' /etc/crontabs/root"
check "no duplicate cron lines (plugin updates default to off)" "[ \$(grep -vc zapret2-luci-selfupdate /etc/crontabs/root) -le 1 ] && [ \$(grep -c zapret2-luci-selfupdate /etc/crontabs/root) = 0 ]"
}

sec_10()
{
echo
echo "================ [t+$(( $(date +%s) - T0 ))s] 10. re-check says up to date ================"
$LUCI/update-pkg.sh -c > /tmp/check2.log 2>&1
check "RESULT (E) after install" "grep -q '^RESULT: (E)' /tmp/check2.log"
grep -E '^(Current installed|RESULT)' /tmp/check2.log | sed 's/^/    /'
}

sec_10b()
{
echo
echo "================ [t+$(( $(date +%s) - T0 ))s] 10b. prerelease and explicit-tag paths ================"
$LUCI/update-pkg.sh -c -p > /tmp/checkp.log 2>&1
check "prerelease check ok"   "grep -q '^Latest release tag: v' /tmp/checkp.log"
grep -E '^Latest release tag' /tmp/checkp.log | sed 's/^/    -p  /'
OLDTAG=$(curl -s "$ZAPRET2_GH_API/releases" | jsonfilter -e '@[1].tag_name')
echo "    previous release in the feed: $OLDTAG"
echo 'RESULT: (L) stale' > /tmp/zapret2.d/latest.txt
$LUCI/update-pkg.sh -u "$OLDTAG" -f > /tmp/tag.log 2>&1; rc=$?
check "install by tag rc=0"   "[ $rc = 0 ]"
check "an install drops the cached update check of the Service page" "[ ! -e /tmp/zapret2.d/latest.txt ]"
check "tag install succeeded" "grep -q '^RESULT: (+)' /tmp/tag.log"
grep -E '^Requested release tag' /tmp/tag.log | sed 's/^/    /'
echo "    marker now: $(cat /opt/zapret2/.zapret2-version)"
check "marker follows the tag" "[ \"\$(cat /opt/zapret2/.zapret2-version)\" = \"${OLDTAG#v}\" ]"
$LUCI/update-pkg.sh -c > /tmp/older.log 2>&1
grep -E '^(Current installed|Latest release tag|RESULT)' /tmp/older.log | sed 's/^/    /'
check "newer release detected after a downgrade" "grep -q '^RESULT: (L)' /tmp/older.log"
check "backup made before the tag install" "[ -s /opt/zapret2.prev.tar.gz ] && grep -q '^Backup of version' /tmp/tag.log"
check "backup excludes the user config" "! tar tzf /opt/zapret2.prev.tar.gz | grep -qx 'zapret2/config'"
check "check reports the backup" "grep -q '^BACKUP: ' /tmp/older.log"
check "changelog printed"     "grep -q '=========== changes since' /tmp/older.log"
check "changelog starts after the installed version" "! sed -n '/changes since/,/^=====*\$/p' /tmp/older.log | grep -qx 'v0.1.0'"
sed -n '/=========== changes since/,/^=====*$/p' /tmp/older.log | head -n 12 | sed 's/^/    /' 
$LUCI/update-pkg.sh -u v9.9.9 > /tmp/badtag.log 2>&1
check "unknown tag rejected"  "grep -q 'ERROR' /tmp/badtag.log"
cp /opt/zapret2.prev.tar.gz /tmp/prev.keep
ZAPRET2_UPD_CHECK=false $LUCI/update-pkg.sh -u @ > /tmp/refuse.log 2>&1; rc=$?
grep -E '^(ERROR|Putting|RESULT)' /tmp/refuse.log | cut -c1-150 | sed 's/^/    /'
check "update: nfqws2 of the new release refuses the settings = the previous version is back" "[ $rc = 218 ] && grep -q 'refuses the settings in use' /tmp/refuse.log && grep -q '^RESULT: (X)' /tmp/refuse.log && [ \"\$(cat /opt/zapret2/.zapret2-version)\" = \"${OLDTAG#v}\" ] && [ -x /opt/zapret2/nfq2/nfqws2 ] && $LUCI/check-opt.sh >/dev/null 2>&1"
cp /tmp/prev.keep /opt/zapret2.prev.tar.gz
}

sec_11()
{
echo
echo "================ [t+$(( $(date +%s) - T0 ))s] 11. background runner (script-exec.sh) ================"
$LUCI/script-exec.sh /tmp/zapret2.d/se11.log $LUCI/update-pkg.sh -c >/dev/null 2>&1
i=0; while [ ! -s /tmp/zapret2.d/se11.log.rc ] && [ $i -lt 60 ]; do sleep 1; i=$((i+1)); done
check "rc file produced"  "[ -f /tmp/zapret2.d/se11.log.rc ]"
check "rc == 0"           "[ \"\$(cat /tmp/zapret2.d/se11.log.rc 2>/dev/null)\" = 0 ]"
check "log captured"      "grep -q 'RESULT:' /tmp/zapret2.d/se11.log"
echo "  --- se.log (rc=$(cat /tmp/zapret2.d/se11.log.rc 2>/dev/null)) ---"
tail -6 /tmp/zapret2.d/se11.log 2>/dev/null | sed 's/^/    /'
}

sec_13()
{
echo
echo "================ [t+$(( $(date +%s) - T0 ))s] 13. rollback of the zapret2 update (update-pkg.sh -r) ================"
LATEST_VER=$(curl -s "$ZAPRET2_GH_API/releases/latest" | jsonfilter -e '@.tag_name'); LATEST_VER=${LATEST_VER#v}
$LUCI/update-pkg.sh -r > /tmp/rb.log 2>&1; rc=$?
sed 's/^/    /' /tmp/rb.log
check "rollback rc=0"             "[ $rc = 0 ]"
check "RESULT (R)"                "grep -q '^RESULT: (R)' /tmp/rb.log"
check "marker back to $LATEST_VER" "[ \"\$(cat /opt/zapret2/.zapret2-version)\" = \"$LATEST_VER\" ]"
check "backup consumed"           "[ ! -f /opt/zapret2.prev.tar.gz ]"
check "config kept by rollback"   "grep -q '^NFQWS2_OPT=' /opt/zapret2/config"
check "nfqws2 still runs"         "/opt/zapret2/nfq2/nfqws2 --version"
$LUCI/update-pkg.sh -r > /tmp/rb2.log 2>&1; rc=$?
check "second rollback refused"   "[ $rc != 0 ] && grep -q 'no backup' /tmp/rb2.log"

mv /etc/init.d/zapret2 /tmp/zapret2.initd.saved 2>/dev/null
}

use_bundled_core()
{
	# The offline update mirror may contain an earlier release.
	local archive version
	for archive in /usr/share/zapret2-luci/bundle/*-openwrt-embedded.tar.gz; do
		[ -f "$archive" ] || return 1
		version=${archive##*/zapret2-v}; version=${version%-openwrt-embedded.tar.gz}
		[ "$(cat /opt/zapret2/.zapret2-version)" = "$version" ] && return 0
		$LUCI/update-pkg.sh -f -u "$archive" > /tmp/test-bundle.log 2>&1 || return 1
		[ "$(cat /opt/zapret2/.zapret2-version)" = "$version" ]
		return $?
	done
}

sec_14()
{
check "use the bundled core for section 14" "use_bundled_core"
echo
echo "================ [t+$(( $(date +%s) - T0 ))s] 14. option check (check-opt.sh, real nfqws2) ================"
SUM0=$(cfgsum)
$LUCI/check-opt.sh > /tmp/co.log 2>&1; rc=$?
sed 's/^/    /' /tmp/co.log | tail -n 8
check "current config passes"     "[ $rc = 0 ] && grep -q 'RESULT: OK' /tmp/co.log"
check "both nfqws2 passes ran"    "grep -q 'dry-run' /tmp/co.log && grep -q 'intercept=0' /tmp/co.log"
echo '--filter-tcp=443 --lua-desync=nosuchfunc' > /tmp/bad1.txt
$LUCI/check-opt.sh -t /tmp/bad1.txt > /tmp/co1.log 2>&1; rc=$?
grep -E 'not exist|RESULT' /tmp/co1.log | sed 's/^/    /'
check "unknown Lua function caught" "[ $rc != 0 ] && grep -q 'RESULT: FAIL lua' /tmp/co1.log && grep -q 'does not exist' /tmp/co1.log"
printf '%s\n' '# comment line' '--filter-tcp=443' '--nosuchoption=1' > /tmp/bad2.txt
$LUCI/check-opt.sh -t /tmp/bad2.txt > /tmp/co2.log 2>&1; rc=$?
check "unknown option caught"     "[ $rc != 0 ] && grep -q 'RESULT: FAIL dry-run' /tmp/co2.log"
echo '--filter-tcp=443 --comment="x"' > /tmp/bad3.txt
$LUCI/check-opt.sh -t /tmp/bad3.txt > /tmp/co3.log 2>&1; rc=$?
check "quotes rejected"           "[ $rc != 0 ] && grep -q 'RESULT: FAIL syntax' /tmp/co3.log"
printf '%s\n' '--filter-tcp=443 --filter-l7=tls' '--payload=tls_client_hello --lua-desync=multisplit:pos=1,midsld' > /tmp/good.txt
$LUCI/check-opt.sh -t /tmp/good.txt > /tmp/co4.log 2>&1; rc=$?
check "multi-line candidate passes" "[ $rc = 0 ]"
printf '%s\n' '--filter-tcp=443 --filter-l7=tls --payload=tls_client_hello --lua-desync=multisplit:pos=1,midsld' '--filter-udp=443 --filter-l7=quic --payload=quic_initial --lua-desync=fake:blob=fake_default_quic' > /tmp/nonew.txt
$LUCI/check-opt.sh -t /tmp/nonew.txt > /tmp/co5.log 2>&1; rc=$?
grep -E 'ERROR|RESULT' /tmp/co5.log | sed 's/^/    /'
check "a profile without --new after it is refused, the place is named" "[ $rc != 0 ] && grep -q 'RESULT: FAIL new' /tmp/co5.log && grep -q 'ERROR: --new is missing after profile 1: --filter-udp=443' /tmp/co5.log"
printf '%s\n' '--filter-tcp=443 --filter-l7=tls --payload=tls_client_hello --lua-desync=multisplit:pos=1,midsld --new' '--filter-udp=443 --filter-l7=quic --payload=quic_initial --lua-desync=fake:blob=fake_default_quic' > /tmp/withnew.txt
$LUCI/check-opt.sh -t /tmp/withnew.txt > /tmp/co6.log 2>&1; rc=$?
check "the same two profiles with --new pass" "[ $rc = 0 ] && grep -q '^profiles: 2' /tmp/co6.log"
sed 's/$/ --new/' /tmp/good.txt | tr '\n' ' ' > /tmp/trail.txt
check "--new after the last profile is refused" "! $LUCI/check-opt.sh -t /tmp/trail.txt > /tmp/co7.log 2>&1 && grep -q 'RESULT: FAIL new' /tmp/co7.log && grep -q 'after the last profile' /tmp/co7.log"
printf '%s\n' '--payload=tls_client_hello --lua-desync=multisplit:pos=1,midsld --new' '--filter-tcp=443 --filter-l7=tls --payload=tls_client_hello --lua-desync=multidisorder:pos=1,midsld' > /tmp/nofilt.txt
$LUCI/check-opt.sh -t /tmp/nofilt.txt > /tmp/cow.log 2>&1; rc=$?
grep -E 'WARNING|ERROR|RESULT' /tmp/cow.log | sed 's/^/    /'
check "zapret2 1.0.8: a profile without a filter in front of another one passes and the warning of nfqws2 is shown" "[ $rc = 0 ] && grep -q '^WARNING ! Profile 1 .*empty filter' /tmp/cow.log"
echo '--interpreter' > /tmp/interp.txt
check "interpreter rejected in service options" "! $LUCI/check-opt.sh -t /tmp/interp.txt >/tmp/interp.log 2>&1 && grep -q 'not a service option' /tmp/interp.log"
if [ "$(cat /opt/zapret2/.zapret2-version)" = 1.0.9 ]; then
	echo '--filter-tcp=443 --lua-desync=wssize_fixer:wsize=1:scale=6' > /tmp/fix109.txt
	check "1.0.9 wssize_fixer dry run" "$LUCI/check-opt.sh -t /tmp/fix109.txt > /tmp/fix109.log 2>&1"
fi
OPT0=$(uci -q get zapret2.config.NFQWS2_OPT)
uci set zapret2.config.NFQWS2_OPT="$(cat /tmp/nonew.txt)"; uci commit zapret2
$LUCI/safe-apply.sh apply 0 sync > /tmp/co8.log 2>&1; rc=$?
check "an apply with a missing --new changes nothing" "[ $rc != 0 ] && grep -q 'RESULT: FAIL new' /tmp/co8.log && [ \"\$(cfgsum)\" = \"$SUM0\" ]"
uci set zapret2.config.NFQWS2_OPT="$OPT0"; uci commit zapret2
check "the strategy that was in use keeps the rule" "uci -q get zapret2.config.NFQWS2_OPT | sed '/^[[:blank:]]*#/d' | ( . $LUCI/comfunc.sh; opt_new_check )"
printf '%s\n' '--filter-udp=443 --filter-l7=quic --payload=all --lua-desync=fake:blob=ext_quic_google:repeats=10' > /tmp/noblob.txt
$LUCI/check-opt.sh -t /tmp/noblob.txt > /tmp/co11.log 2>&1; rc=$?
grep -E 'ERROR|RESULT' /tmp/co11.log | cut -c1-150 | sed 's/^/    /'
check "a catalog blob used without its --blob= declaration is refused, the line to add is named" "[ $rc != 0 ] && grep -q 'RESULT: FAIL blob' /tmp/co11.log && grep -q 'add --blob=ext_quic_google:@/etc/zapret2-luci/blobs/ext_quic_google.bin' /tmp/co11.log"
printf '%s\n' '--blob=myfake:@/opt/zapret2/files/fake/quic_initial_www_google_com.bin' '--filter-udp=443 --filter-l7=quic --payload=quic_initial --lua-desync=fake:blob=myfake:repeats=2 --lua-desync=fake:blob=fake_default_quic --lua-desync=fake:blob=0x00000000' > /tmp/okblob.txt
check "declared, built-in and hex blobs pass" "$LUCI/check-opt.sh -t /tmp/okblob.txt > /tmp/co12.log 2>&1 && ! grep -q WARNING /tmp/co12.log"
printf '%s\n' '--filter-udp=4192 --out-range=-n3 --lua-desync=fake:blob=some_name:repeats=2' > /tmp/unkblob.txt
$LUCI/check-opt.sh -t /tmp/unkblob.txt > /tmp/co13.log 2>&1; rc=$?
check "another unknown blob name is reported but does not block the apply" "[ $rc = 0 ] && grep -q 'WARNING: blob some_name (profile 1) is not declared' /tmp/co13.log"
printf '%s\n' '--filter-tcp=443 --filter-l7=tls --payload=tls_client_hello --lua-desync=tls_client_hello_clone:blob=mych:sni_del --lua-desync=fake:blob=mych:tcp_seq=-3000 --lua-desync=multisplit' > /tmp/clone.txt
check "a blob made by tls_client_hello_clone in the profile is known" "$LUCI/check-opt.sh -t /tmp/clone.txt > /tmp/co14.log 2>&1 && ! grep -q WARNING /tmp/co14.log"
awk 'BEGIN { for (i = 1; i <= 1024; i++) printf "--filter-mark=%d/0xFFFF --filter-tcp=443 --filter-l7=tls --hostlist-exclude=/opt/zapret2/ipset/zapret-hosts-user-exclude.txt --payload=tls_client_hello --lua-desync=fake:blob=fake_default_tls:tcp_md5:repeats=1 --lua-desync=multidisorder:pos=1,midsld%s\n", i, (i < 1024 ? " --new" : "") }' > /tmp/big.txt
tb=$(date +%s); $LUCI/check-opt.sh -t /tmp/big.txt > /tmp/co9.log 2>&1; rc=$?; tb=$(( $(date +%s) - tb ))
echo "    1024 profiles checked in $tb s"
check "a group of 1024 profiles is checked in seconds (the shell does not crawl over the long line)" "[ $rc = 0 ] && grep -q '^profiles: 1024' /tmp/co9.log && [ $tb -le 3 ]"
printf '%s\n' '--filter-tcp=443 --filter-l7=tls <HOSTLIST> --payload=tls_client_hello --lua-desync=multisplit:pos=1,midsld' > /tmp/hl.txt
$LUCI/check-opt.sh -t /tmp/hl.txt -p > /tmp/co10.log 2>&1; rc=$?
check "the <HOSTLIST> placeholder is still expanded for the check" "[ $rc = 0 ] && grep '^CMDLINE:' /tmp/co10.log | grep -q -- '--hostlist' && ! grep '^CMDLINE:' /tmp/co10.log | grep -q '<HOSTLIST>'"
check "live config untouched"     "[ \"\$(cfgsum)\" = \"$SUM0\" ]"
}

sec_15()
{
echo
echo "================ [t+$(( $(date +%s) - T0 ))s] 15. apply with validation and rollback (safe-apply.sh) ================"
SA=$LUCI/safe-apply.sh
setopt() { uci set zapret2.config.NFQWS2_OPT="$1"; uci commit zapret2; }
GOOD='--filter-tcp=443 --filter-l7=tls --payload=tls_client_hello --lua-desync=multisplit:pos=1,midsld'
setopt "--comment=Strategy__base $GOOD"; $SA apply 0 restart >/dev/null 2>&1
check "baseline applied"          "grep -q 'Strategy__base' /opt/zapret2/config"
SUM1=$(cfgsum)
setopt "--comment=Strategy__bad --lua-desync=nosuchfunc"
$SA apply 60 restart > /tmp/sa1.log 2>&1; rc=$?
check "bad settings rejected"     "[ $rc = 11 ]"
check "live config unchanged"     "[ \"\$(cfgsum)\" = \"$SUM1\" ]"
check "nothing armed"             "$SA status | grep -q 'state: idle'"
check "last says rejected"        "$SA status | grep -q 'rejected'"
setopt "--comment=Strategy__new1 $GOOD"
$SA apply 60 restart > /tmp/sa2.log 2>&1; rc=$?
sed 's/^/    /' /tmp/sa2.log | tail -n 3
check "good settings applied"     "[ $rc = 0 ] && grep -q 'Strategy__new1' /opt/zapret2/config"
check "rollback armed"            "$SA status | grep -q 'state: armed left='"
check "watchdog running"          "kill -0 \$(cat /tmp/zapret2.d/safeapply/watchdog.pid)"
$SA confirm >/dev/null 2>&1
check "confirm disarms"           "$SA status | grep -q 'state: idle'"
check "watchdog gone"             "[ ! -f /tmp/zapret2.d/safeapply/watchdog.pid ]"
check "confirmed settings kept"   "grep -q 'Strategy__new1' /opt/zapret2/config"
setopt "--comment=Strategy__new2 $GOOD"; $SA apply 60 restart >/dev/null 2>&1
setopt "--comment=Strategy__new3 $GOOD"; $SA apply 60 restart >/dev/null 2>&1
check "second apply keeps waiting" "$SA status | grep -q 'state: armed'"
$SA rollback > /tmp/sa3.log 2>&1
check "manual rollback to last confirmed" "grep -q 'Strategy__new1' /opt/zapret2/config"
check "uci follows the rollback"  "uci -q get zapret2.config.NFQWS2_OPT | grep -q 'Strategy__new1'"
check "idle after rollback"       "$SA status | grep -q 'state: idle'"
setopt "--comment=Strategy__new4 $GOOD"; $SA apply 3 restart >/dev/null 2>&1
check "short timer armed"         "grep -q 'Strategy__new4' /opt/zapret2/config"
sleep 7
check "automatic rollback"        "grep -q 'Strategy__new1' /opt/zapret2/config"
check "last says automatic"       "$SA status | grep -q 'automatically'"
$SA apply 60 restart > /tmp/sa4.log 2>&1
check "unchanged apply not armed" "grep -q 'settings unchanged' /tmp/sa4.log && $SA status | grep -q 'state: idle'"
check "config still valid sh"     "sh -n /opt/zapret2/config"
rm -rf /etc/zapret2-luci/history
setopt "--comment=Strategy__h1 $GOOD"; $SA apply 0 restart >/dev/null 2>&1
setopt "--comment=Strategy__h2 $GOOD"; $SA apply 0 restart >/dev/null 2>&1
check "apply without a timer is not armed" "$SA status | grep -q 'state: idle' && grep -q Strategy__h2 /opt/zapret2/config"
check "history keeps the replaced configs" "$SA status | grep -q '^history: 2' && $SA status | grep -q '^prev: 20'"
check "newest entry = the config before the last apply" "grep -q Strategy__h1 \$(ls /etc/zapret2-luci/history/*.conf | sort -r | head -n 1)"
$SA rollback > /tmp/sa5.log 2>&1
check "rollback without a pending apply goes one back" "grep -q 'rolled back to the config of' /tmp/sa5.log && grep -q Strategy__h1 /opt/zapret2/config && uci -q get zapret2.config.NFQWS2_OPT | grep -q Strategy__h1"
$SA rollback >/dev/null 2>&1
check "and one more back"         "grep -q Strategy__new1 /opt/zapret2/config && $SA status | grep -q '^history: 0'"
[ -e /etc/init.d/zapret2 ] || [ -L /etc/init.d/zapret2 ] && mv /etc/init.d/zapret2 /tmp/initd.keep
printf '%s\n' '#!/bin/sh' 'case "$1" in' ' start|restart) if grep -q Strategy__dies /opt/zapret2/config; then rm -f /tmp/fake-nfq.up; else : > /tmp/fake-nfq.up; fi ;;' ' running) [ -f /tmp/fake-nfq.up ] ;;' 'esac' > /etc/init.d/zapret2; chmod 755 /etc/init.d/zapret2
: > /tmp/fake-nfq.up
setopt "--comment=Strategy__lives $GOOD"; SAFEAPPLY_NFQ_CHECK='test -f /tmp/fake-nfq.up' $SA apply 0 restart > /tmp/sa-up.log 2>&1; rc1=$?
h1=$($SA status | sed -n 's/^history: //p')
setopt "--comment=Strategy__dies $GOOD"; SAFEAPPLY_NFQ_CHECK='test -f /tmp/fake-nfq.up' $SA apply 0 restart > /tmp/sa-dies.log 2>&1; rc2=$?
tail -n 2 /tmp/sa-dies.log | sed 's/^/    /'
check "apply: nfqws2 gone after the change = the previous config is back, the service restarted with it, UCI follows" "[ $rc1 = 0 ] && grep -q '^applied' /tmp/sa-up.log && [ $rc2 = 14 ] && grep -q 'did not start with the new settings' /tmp/sa-dies.log && grep -q Strategy__lives /opt/zapret2/config && ! grep -q Strategy__dies /opt/zapret2/config && uci -q get zapret2.config.NFQWS2_OPT | grep -q Strategy__lives && [ -f /tmp/fake-nfq.up ] && [ \"\$($SA status | sed -n 's/^history: //p')\" = \"$h1\" ] && $SA status | grep -q 'state: idle'"
printf '%s\n' '#!/bin/sh' 'grep -q Strategy__bad /opt/zapret2/config && [ "$1" = b.test ] && exit 1' 'grep -qx "$1" /tmp/chg.open' > /tmp/chgprobe.sh; chmod 755 /tmp/chgprobe.sh
printf '%s\n' a.test b.test > /tmp/chg.open
export CHG_STATE=/tmp/chgt CHG_DOMAINS='a.test b.test c.test' CHG_PROBE=/tmp/chgprobe.sh CHG_FG=1 CHG_WAIT=0
CHS=$LUCI/chgcheck.sh
setopt "--comment=Strategy__fine $GOOD"; SAFEAPPLY_NFQ_CHECK='test -f /tmp/fake-nfq.up' $SA apply 0 restart > /tmp/sa-chg1.log 2>&1
C1=$($CHS status)
setopt "--comment=Strategy__bad $GOOD"; SAFEAPPLY_NFQ_CHECK='test -f /tmp/fake-nfq.up' $SA apply 0 restart > /tmp/sa-chg2.log 2>&1
C2=$($CHS status); C2I=$($LUCI/status-info.sh | grep '^CHANGE=')
check "after any config change: what opened before is tried again - nothing lost is said so, a name that stopped opening is named (status, the Service page, the log)" "echo '$C1' | grep -qx 'done|[0-9]*|2|2|' && echo '$C2' | grep -qx 'done|[0-9]*|2|1|b.test' && echo '$C2I' | grep -qx 'CHANGE=done|[0-9]*|2|1|b.test'"
SAFEAPPLY_NFQ_CHECK='test -f /tmp/fake-nfq.up' $SA apply 0 restart > /tmp/sa-chg3.log 2>&1; C3=$($CHS status)
SAFEAPPLY_NFQ_CHECK='test -f /tmp/fake-nfq.up' $SA rollback > /tmp/sa-chg4.log 2>&1; C4=$($CHS status)
check "change check: an apply that changes nothing keeps the finding, rolling the config back drops it" "[ '$C3' = '$C2' ] && [ -z '$C4' ] && grep -q Strategy__fine /opt/zapret2/config"
rm -f /tmp/fake-nfq.up
setopt "--comment=Strategy__off1 $GOOD"; SAFEAPPLY_NFQ_CHECK='test -f /tmp/fake-nfq.up' $SA apply 0 restart > /dev/null 2>&1
check "change check: a zapret2 that is not running is not measured" "[ -z \"\$($CHS status)\" ]"
rm -f /tmp/fake-nfq.up
unset CHG_STATE CHG_DOMAINS CHG_PROBE CHG_FG CHG_WAIT; rm -f /tmp/chgt.* /tmp/chg.open /tmp/chgprobe.sh
setopt "--comment=Strategy__dies $GOOD"; SAFEAPPLY_NFQ_CHECK='test -f /tmp/fake-nfq.up' $SA apply 0 restart > /tmp/sa-off.log 2>&1; rc=$?
check "apply: a zapret2 that was not running is not second-guessed" "[ $rc = 0 ] && grep -q '^applied' /tmp/sa-off.log && grep -q Strategy__dies /opt/zapret2/config"
printf '%s\n' '#!/bin/sh' 'case "$1" in' ' start|restart) echo "$1" >> /tmp/fake-init.log; : > /tmp/fake-nfq.up ;;' 'esac' > /etc/init.d/zapret2; chmod 755 /etc/init.d/zapret2
: > /tmp/fake-nfq.up; : > /tmp/fake-init.log
setopt "--comment=Strategy__a1 $GOOD"; SAFEAPPLY_NFQ_CHECK='test -f /tmp/fake-nfq.up' $SA apply 0 auto > /tmp/sa-a1.log 2>&1; rc1=$?
SAFEAPPLY_NFQ_CHECK='test -f /tmp/fake-nfq.up' $SA apply 0 auto > /tmp/sa-a2.log 2>&1; rc2=$?
check "auto: a changed config restarts a running zapret2, the same config again restarts nothing" "[ $rc1 = 0 ] && grep -q '^reload: restart\$' /tmp/sa-a1.log && grep -q '^applied' /tmp/sa-a1.log && [ $rc2 = 0 ] && grep -q '^settings unchanged, nothing restarted\$' /tmp/sa-a2.log && [ \$(grep -c . /tmp/fake-init.log) = 1 ] && grep -q Strategy__a1 /opt/zapret2/config"
: > /tmp/fake-init.log
setopt "--comment=Strategy__a2 $GOOD"
( SAFEAPPLY_NFQ_CHECK='test -f /tmp/fake-nfq.up' $SA apply 0 auto > /tmp/sa-a3.log 2>&1 & SAFEAPPLY_NFQ_CHECK='test -f /tmp/fake-nfq.up' $SA apply 0 auto > /tmp/sa-a4.log 2>&1; wait )
check "auto: two applies of one change at the same time restart zapret2 once, the lock is gone after them" "[ \$(grep -c . /tmp/fake-init.log) = 1 ] && grep -q Strategy__a2 /opt/zapret2/config && cat /tmp/sa-a3.log /tmp/sa-a4.log | grep -q '^settings unchanged, nothing restarted\$' && [ ! -e /tmp/zapret2.d/safeapply/lock ]"
mkdir -p /tmp/zapret2.d/safeapply/lock; echo 999999 > /tmp/zapret2.d/safeapply/lock/pid
setopt "--comment=Strategy__a3 $GOOD"; rm -f /tmp/fake-nfq.up; $SA apply 0 auto > /tmp/sa-a5.log 2>&1; rc=$?
check "auto: the lock of an apply that died is taken over; zapret2 stopped = the config only" "[ $rc = 0 ] && grep -q '^reload: sync\$' /tmp/sa-a5.log && grep -q Strategy__a3 /opt/zapret2/config && [ ! -e /tmp/zapret2.d/safeapply/lock ]"
rm -f /etc/init.d/zapret2 /tmp/fake-nfq.up /tmp/fake-init.log
[ -e /tmp/initd.keep ] || [ -L /tmp/initd.keep ] && mv /tmp/initd.keep /etc/init.d/zapret2
setopt "--comment=Strategy__new1 $GOOD"; $SA apply 0 sync >/dev/null 2>&1; rm -rf /etc/zapret2-luci/history
rm -f /tmp/pwn1 /tmp/pwn2; cp /opt/zapret2/config /tmp/cfg.keep2
fw=$(uci -q get zapret2.config.FWTYPE)
uci set zapret2.config.FWTYPE='nftables;touch /tmp/pwn1'; uci commit zapret2
$SA apply 0 sync > /tmp/sa-inj1.log 2>&1; rc1=$?
if [ -n "$fw" ]; then uci set zapret2.config.FWTYPE="$fw"; else uci -q delete zapret2.config.FWTYPE; fi
setopt "--comment=x\$(touch /tmp/pwn2) $GOOD"
$SA apply 0 sync > /tmp/sa-inj2.log 2>&1; rc2=$?
grep -h 'ERROR' /tmp/sa-inj1.log /tmp/sa-inj2.log | cut -c1-140 | sed 's/^/    /'
check "a value that would be shell code in the config is refused, nothing written, nothing run" "[ $rc1 != 0 ] && [ $rc2 != 0 ] && [ ! -e /tmp/pwn1 ] && [ ! -e /tmp/pwn2 ] && cmp -s /tmp/cfg.keep2 /opt/zapret2/config && grep -q 'FWTYPE: only letters' /tmp/sa-inj1.log && grep -q 'NFQWS2_OPT: .* are not allowed' /tmp/sa-inj2.log"
setopt "--comment=Strategy__new1 $GOOD"; $SA apply 0 sync >/dev/null 2>&1; rm -rf /etc/zapret2-luci/history
cp /opt/zapret2/config /tmp/cfg.keep; mkdir -p /etc/zapret2-luci/history
sed 's/--lua-desync=[a-z_]*/--lua-desync=nosuchfunc/' /opt/zapret2/config > /etc/zapret2-luci/history/9999999999.conf
$SA rollback > /tmp/sa-bad.log 2>&1; rc=$?
sed 's/^/    /' /tmp/sa-bad.log | cut -c1-140
check "rollback: a previous config nfqws2 refuses is not put back" "[ $rc = 11 ] && grep -q 'refuses the previous config' /tmp/sa-bad.log && cmp -s /tmp/cfg.keep /opt/zapret2/config"
rm -f /etc/zapret2-luci/history/9999999999.conf
$SA rollback > /tmp/sa6.log 2>&1; rc=$?
check "nothing left to roll back" "[ $rc = 1 ] && grep -q 'no previous config saved' /tmp/sa6.log"
for i in 1 2 3 4 5 6 7; do setopt "--comment=Strategy__k$i $GOOD"; $SA apply 0 sync >/dev/null 2>&1; done
check "history keeps the newest 5" "[ \$(ls /etc/zapret2-luci/history/*.conf | wc -l) = 5 ] && grep -q Strategy__k6 \$(ls /etc/zapret2-luci/history/*.conf | sort -r | head -n 1)"
rm -rf /etc/zapret2-luci/saved
$SA save 'before test' > /tmp/sa7.log 2>&1
check "save a named config" "grep -q 'saved as' /tmp/sa7.log && $SA saved | grep -q '^saved|[0-9]*|20[0-9-]* [0-9:]*|before test$'"
setopt "--comment=Strategy__s2 $GOOD"; $SA apply 0 sync >/dev/null 2>&1
sid=$( $SA saved | awk -F'|' '$1 == "saved" { print $2; exit }' )
$SA restore "$sid" > /tmp/sa8.log 2>&1
check "restore a saved config, the replaced one can be rolled back" "grep -q 'restored' /tmp/sa8.log && grep -q Strategy__k7 /opt/zapret2/config && uci -q get zapret2.config.NFQWS2_OPT | grep -q Strategy__k7 && grep -q Strategy__s2 \$(ls /etc/zapret2-luci/history/*.conf | sort -r | head -n 1) && $SA saved | grep -q '^prev|'"
uci set zapret2.config.WATCH_DOMAINS='kept.test'; uci commit zapret2; echo '{"autotune":{"use_tls":true}}' > /etc/zapret2-luci/ui-prefs.json; rm -f /etc/zapret2-luci/pin.off
$SA save 'with settings' > /dev/null 2>&1; sid2=$( $SA saved | awk -F'|' '$1 == "saved" && $4 == "with settings" { print $2; exit }' )
uci set zapret2.config.WATCH_DOMAINS='changed.test'; uci commit zapret2; echo '{"autotune":{"use_tls":false}}' > /etc/zapret2-luci/ui-prefs.json; : > /etc/zapret2-luci/pin.off
$SA restore "$sid2" > /tmp/sa9.log 2>&1
SW=$(uci -q get zapret2.config.WATCH_DOMAINS)
check "a saved config keeps every setting: the options that are not in the zapret2 config, the inputs and checkboxes of the pages, the switches - all back on a restore (the config itself was the same)" "grep -q 'restored' /tmp/sa9.log && [ '$SW' = kept.test ] && grep -q 'use_tls.:true' /etc/zapret2-luci/ui-prefs.json && [ ! -f /etc/zapret2-luci/pin.off ]"
$SA delete "$sid2" > /dev/null 2>&1
check "a deleted saved config leaves nothing of its settings behind" "! ls /etc/zapret2-luci/saved/ 2>/dev/null | grep -q '^$sid2[.]'"
uci -q delete zapret2.config.WATCH_DOMAINS; uci commit zapret2; rm -f /etc/zapret2-luci/ui-prefs.json
for n in n2 n3 n4 n5; do $SA save "$n" >/dev/null 2>&1; done
$SA save n6 > /tmp/sa9.log 2>&1; rc=$?
check "at most 5 saved configs" "[ $rc = 3 ] && [ \$($SA saved | grep -c '^saved|') = 5 ]"
$SA delete "$sid" >/dev/null 2>&1
check "delete a saved config" "[ \$($SA saved | grep -c '^saved|') = 4 ] && ! $SA saved | grep -q 'before test'"
check "bad name and id refused" "! $SA save 'a;b' >/dev/null 2>&1 && ! $SA restore '1;x' >/dev/null 2>&1 && ! $SA delete ../x >/dev/null 2>&1"

$LUCI/safe-apply.sh apply 0 reload > /tmp/sa-rl.log 2>&1; rc=$?
check "reload with zapret2 stopped: config only" "[ $rc = 0 ] && ! pidof nfqws2 >/dev/null && grep -q '^reload: sync\$' /tmp/sa-rl.log"
check "unknown action still refused" "! $LUCI/safe-apply.sh apply 0 reboot >/dev/null 2>&1"
OPT1=$(uci -q get zapret2.config.NFQWS2_OPT)
printf '%s\n' '--filter-tcp=443 --filter-l7=tls --payload=tls_client_hello --lua-desync=multisplit:pos=3 --new' '--filter-udp=443 --filter-l7=quic --payload=quic_initial --lua-desync=fake:blob=fake_default_quic:repeats=4' > /tmp/opt-good.txt
$LUCI/safe-apply.sh opt /tmp/opt-good.txt > /tmp/sa-opt.log 2>&1; rc=$?
check "opt: written to UCI and to the config in one call" "[ $rc = 0 ] && grep -q '^reload: sync\$' /tmp/sa-opt.log && uci -q get zapret2.config.NFQWS2_OPT | grep -q 'multisplit:pos=3' && grep -q 'multisplit:pos=3 --new --filter-udp=443' /opt/zapret2/config"
check "opt: the replaced config went to the history" "$LUCI/safe-apply.sh status | grep -q '^history: [1-9]'"
SUMO=$(cfgsum)
printf '%s\n' '--filter-tcp=443 --lua-desync=nosuchfunc' > /tmp/opt-bad.txt
$LUCI/safe-apply.sh opt /tmp/opt-bad.txt > /tmp/sa-opt2.log 2>&1; rc=$?
check "opt: a value nfqws2 refuses changes neither the config nor UCI" "[ $rc != 0 ] && grep -q 'left as it was' /tmp/sa-opt2.log && [ \"\$(cfgsum)\" = \"$SUMO\" ] && uci -q get zapret2.config.NFQWS2_OPT | grep -q 'multisplit:pos=3' && ! uci -q get zapret2.config.NFQWS2_OPT | grep -q nosuchfunc"
echo '--filter-tcp=443 --lua-desync=multisplit --comment=`id`' > /tmp/opt-bad2.txt
check "opt: shell characters, an empty or missing file refused" "! $LUCI/safe-apply.sh opt /tmp/opt-bad2.txt >/dev/null 2>&1 && ! $LUCI/safe-apply.sh opt /tmp/nosuchfile >/dev/null 2>&1 && : > /tmp/opt-empty.txt && ! $LUCI/safe-apply.sh opt /tmp/opt-empty.txt >/dev/null 2>&1 && [ \"\$(cfgsum)\" = \"$SUMO\" ]"
$LUCI/safe-apply.sh debug 1 > /tmp/sa-dbg.log 2>&1; rc=$?
check "debug 1: debug logs on in UCI and in the config" "[ $rc = 0 ] && [ \"\$(uci -q get zapret2.config.DAEMON_LOG_ENABLE)\" = 1 ] && grep -q '^DAEMON_LOG_ENABLE=1' /opt/zapret2/config"
$LUCI/safe-apply.sh debug 0 >/dev/null 2>&1
check "debug 0: off again; other values refused" "grep -q '^DAEMON_LOG_ENABLE=0' /opt/zapret2/config && ! $LUCI/safe-apply.sh debug yes >/dev/null 2>&1"
uci set zapret2.config.NFQWS2_OPT="$OPT1"; uci commit zapret2; $LUCI/safe-apply.sh apply 0 sync >/dev/null 2>&1
}

sec_16()
{
echo
echo "================ [t+$(( $(date +%s) - T0 ))s] 16. custom.d examples (customd.sh) ================"
$LUCI/customd.sh list > /tmp/cd.log 2>&1
head -n 3 /tmp/cd.log | cut -c1-110 | sed 's/^/    /'
check "examples listed"           "grep -q '^50-quic4all|off|' /tmp/cd.log"
check "descriptions present"      "grep -q '^50-quic4all|off|.*QUIC' /tmp/cd.log"
$LUCI/customd.sh enable 50-quic4all >/dev/null 2>&1
check "enable copies"             "cmp -s /opt/zapret2/init.d/custom.d.examples.linux/50-quic4all $CD/50-quic4all"
check "listed as on"              "$LUCI/customd.sh list | grep -q '^50-quic4all|on|'"
echo '# local edit' >> $CD/50-quic4all
check "listed as modified"        "$LUCI/customd.sh list | grep -q '^50-quic4all|modified|'"
$LUCI/customd.sh disable 50-quic4all >/dev/null 2>&1; rc=$?
check "edited copy kept without -f" "[ $rc = 4 ] && [ -f $CD/50-quic4all ]"
$LUCI/customd.sh disable 50-quic4all -f >/dev/null 2>&1
check "disable -f removes"        "[ ! -f $CD/50-quic4all ]"
$LUCI/customd.sh enable ../../../../etc/passwd >/dev/null 2>&1; rc=$?
check "path traversal rejected"   "[ $rc = 2 ]"
$LUCI/customd.sh show 50-quic4all | grep -q zapret_custom
check "show prints the example"   "[ $? = 0 ]"
}

sec_17()
{
echo
echo "================ [t+$(( $(date +%s) - T0 ))s] 17. blockcheck runner (blockcheck.sh, stub blockcheck2) ================"
cat > /tmp/bc-quick.sh <<'EOS'
#!/bin/sh
echo "DOMAINS=$DOMAINS SCANLEVEL=$SCANLEVEL IPVS=$IPVS REPEATS=$REPEATS PARALLEL=$PARALLEL TLS13=$ENABLE_HTTPS_TLS13 QUIC=$ENABLE_HTTP3"
echo "CURL_OPT=$CURL_OPT"
nft list table inet zapret2_bcshield >/dev/null 2>&1 && echo "SHIELD=up"
echo "* SUMMARY"
echo "curl_test_https_tls13 ipv4 rutracker.org : nfqws2 --payload=tls_client_hello --lua-desync=multisplit"
exit 0
EOS
cat > /tmp/bc-long.sh <<'EOS'
#!/bin/sh
echo "long stub started"
sleep 120
EOS
cat > /tmp/bc-par.sh <<'EOS'
#!/bin/sh
d=$DOMAINS
echo "$(date +%s) start" > /tmp/bcpar.$d
echo "testing $d"
sleep 3
echo "* SUMMARY"
echo "curl_test_https_tls13 ipv4 $d : nfqws2 --payload=tls_client_hello --lua-desync=multisplit:pos=2"
echo "curl_test_https_tls13 ipv4 $d : nfqws2 --payload=tls_client_hello --lua-desync=only:$d"
echo "$(date +%s) end" >> /tmp/bcpar.$d
exit 0
EOS
chmod 755 /tmp/bc-quick.sh /tmp/bc-long.sh /tmp/bc-par.sh
for bad in "a;b quick tls13 4 1 2 15 1" "x.org slow tls13 4 1 2 15 1" "x.org quick tls14 4 1 2 15 1" \
           "x.org quick tls13 5 1 2 15 1" "x.org quick tls13 4 11 2 15 1" "x.org quick tls13 4 1 2 1 1" \
           "x.org quick tls13 4 1 2 15 5" "x.org quick tls13 4 1 2 15"; do
	BLOCKCHECK2=/tmp/bc-quick.sh $BC start $(echo $bad | cut -d' ' -f1) $(echo $bad | cut -d' ' -f2-) >/dev/null 2>&1
	check "rejected: $bad" "[ $? = 2 ]"
done
BLOCKCHECK2=/tmp/bc-quick.sh $BC start rutracker.org,x.com quick tls13,quic 4 2 2 15 1 >/dev/null 2>&1
i=0; while ! $BC status | grep -q finished && [ $i -lt 20 ]; do sleep 1; i=$((i+1)); done
$BC status | sed 's/^/    /'
check "run finished rc=0"         "$BC status | grep -q 'finished rc=0'"
check "parameters reached blockcheck2" "grep -q 'DOMAINS=rutracker.org x.com SCANLEVEL=quick IPVS=4 REPEATS=2 PARALLEL=1 TLS13=1 QUIC=1' /tmp/zapret2.d/blockcheck.log"
check "summary in the log"        "grep -q '^\* SUMMARY' /tmp/zapret2.d/blockcheck.log"
check "isolated: curl bound to the shielded ports, shield up during the run, gone after" "grep -q '^CURL_OPT=--local-port 62000-62999$' /tmp/zapret2.d/blockcheck.log && grep -q '^SHIELD=up$' /tmp/zapret2.d/blockcheck.log && ! nft list table inet zapret2_bcshield"
grep -q 'at1.test' /etc/hosts || echo "$STUB_IP at1.test at2.test stall.test" >> /etc/hosts
grep -q ' dpi.test' /etc/hosts || echo "$STUB_IP dpi.test" >> /etc/hosts
grep -q ' silent.test' /etc/hosts || echo "$STUB_SILENT silent.test" >> /etc/hosts
BLOCKCHECK_PRE=1 DIAG_NEUTRAL_SNI=at1.test DIAG_CURL_OPT=-k DIAG_TMO=2 BLOCKCHECK2=/tmp/bc-quick.sh $BC start at2.test,silent.test,dpi.test quick tls13 4 1 1 15 1 >/dev/null 2>&1
i=0; while ! $BC status | grep -q finished && [ $i -lt 40 ]; do sleep 1; i=$((i+1)); done
grep '^###' /tmp/zapret2.d/blockcheck.log | sed 's/^/    /'
check "before blockcheck2: the domain filtered by address is not tested, the open one and the name blocked by the provider are" "$BC status | grep -q 'finished rc=0' && grep -q '^### not tested (filtered by address / a proxy of the router): silent.test (addr)\$' /tmp/zapret2.d/blockcheck.log && grep -q '^### tested: at2.test dpi.test\$' /tmp/zapret2.d/blockcheck.log && grep -q 'DOMAINS=at2.test dpi.test ' /tmp/zapret2.d/blockcheck.log && grep -qx '#pre|dpi.test|$STUB_IP|0|2|3|0|3|name' /tmp/zapret2.d/blockcheck.log"
BLOCKCHECK_PRE=1 DIAG_NEUTRAL_SNI=at1.test DIAG_CURL_OPT=-k DIAG_TMO=2 BLOCKCHECK2=/tmp/bc-quick.sh $BC start silent.test quick tls13 4 1 1 15 1 >/dev/null 2>&1
i=0; while ! $BC status | grep -q finished && [ $i -lt 40 ]; do sleep 1; i=$((i+1)); done
check "before blockcheck2: nothing left that a strategy could open = said, blockcheck2 not run" "$BC status | grep -q 'finished rc=3' && grep -q '^### nothing left to test' /tmp/zapret2.d/blockcheck.log && ! grep -q 'DOMAINS=' /tmp/zapret2.d/blockcheck.log && ! nft list table inet zapret2_bcshield"
rm -rf /tmp/bcyt; mkdir -p /tmp/bcyt
echo '{"url":"https://rr2---sn-bcca-x1.googlevideo.com/videoplayback?expire=1&mn=sn-bcca-x1%2Csn-bccg&ms=au"}' > /tmp/bcyt/player
for h in "$STUB_IP www.youtube.com" "$STUB_IP rr2---sn-bcca-x1.googlevideo.com" "$STUB_IP rr2---sn-bccg.googlevideo.com" "$STUB_IP rr1---sn-bcca-x1.googlevideo.com" "$STUB_IP rr1---sn-bccg.googlevideo.com"; do
	grep -q " ${h#* }" /etc/hosts || echo "$h" >> /etc/hosts
done
BLOCKCHECK_PRE=1 DIAG_YT_TEST=/tmp/bcyt DIAG_NFQ_CHECK=true DIAG_SC_WAIT=1 DIAG_NEUTRAL_SNI=at1.test DIAG_CURL_OPT=-k DIAG_TMO=2 BLOCKCHECK2=/tmp/bc-quick.sh $BC start www.youtube.com quick tls13 4 1 1 15 1 >/dev/null 2>&1
i=0; while ! $BC status | grep -q finished && [ $i -lt 60 ]; do sleep 1; i=$((i+1)); done
grep '^### YouTube' /tmp/zapret2.d/blockcheck.log | sed 's/^/    /'
check "before blockcheck2 on YouTube: the cache measured against Google on the same videos, shown only" "grep -q '^### YouTube cache: the cache of the provider answered 2 of 2 video requests within 5 s, the servers of Google 2 of 2 (shown only' /tmp/zapret2.d/blockcheck.log && grep -qx '#sc|2|2|2|2|off|off|blockcheck' /tmp/zapret2.d/blockcheck.log"
rm -rf /tmp/bcyt; $DG skipcache off >/dev/null 2>&1; rm -f /tmp/zapret2.d/sc.last
nft -f - <<'EON'
add table inet zt_live
add chain inet zt_live post { type filter hook postrouting priority 101; }
add chain inet zt_live pre { type filter hook prerouting priority -99; }
add rule inet zt_live post tcp dport 443 mark and 0x40000000 == 0 drop
add rule inet zt_live pre tcp sport 443 mark and 0x40000000 == 0 drop
EON
sh -c ". $LUCI/comfunc.sh; bc_shield_up"
check "shield: blockcheck2's ports pass a running zapret2, both directions" "curl -sk -o /dev/null --max-time 4 --local-port 62000-62999 https://$STUB_IP/"
check "shield: other connections are left to zapret2" "! curl -sk -o /dev/null --max-time 4 https://$STUB_IP/"
sh -c ". $LUCI/comfunc.sh; bc_shield_down"
nft delete table inet zt_live

cp /etc/hosts /tmp/hosts.saved
printf '%s\n' '10.9.9.1 a.test b.test' '10.9.9.2 c.test' >> /etc/hosts
rm -f /tmp/bcpar.*
BLOCKCHECK2=/tmp/bc-par.sh $BC start a.test,b.test,c.test quick tls13 4 1 2 15 3 >/dev/null 2>&1
i=0; while ! $BC status | grep -q finished && [ $i -lt 30 ]; do sleep 1; i=$((i+1)); done
cp /tmp/hosts.saved /etc/hosts
for d in a b c; do echo "    $d.test: $(tr '\n' ' ' < /tmp/bcpar.$d.test 2>/dev/null)"; done
sed -n '/^\* SUMMARY/,$p' /tmp/zapret2.d/blockcheck.log | head -n 10 | sed 's/^/    /'
s_a=$(awk '/start/{print $1}' /tmp/bcpar.a.test); e_a=$(awk '/end/{print $1}' /tmp/bcpar.a.test)
s_b=$(awk '/start/{print $1}' /tmp/bcpar.b.test); e_b=$(awk '/end/{print $1}' /tmp/bcpar.b.test)
s_c=$(awk '/start/{print $1}' /tmp/bcpar.c.test); e_c=$(awk '/end/{print $1}' /tmp/bcpar.c.test)
check "parallel run finished rc=0" "$BC status | grep -q 'finished rc=0'"
check "c.test ran next to a or b (parallel)" "[ $s_c -lt $e_a ] || [ $s_c -lt $e_b ]"
check "a.test and b.test (same address) never overlapped" "[ $e_a -le $s_b ] || [ $e_b -le $s_a ]"
check "own log per domain, no foreign lines" "grep -q 'only:a.test' /tmp/zapret2.d/blockcheck.d/a.test.log && ! grep -qE 'only:(b|c).test' /tmp/zapret2.d/blockcheck.d/a.test.log"
check "main log lines prefixed with the domain" "grep -q '^\[c.test\] testing c.test' /tmp/zapret2.d/blockcheck.log"
check "merged SUMMARY has all domains" "[ \$(sed -n '/^\* SUMMARY/,/^\* COMMON/p' /tmp/zapret2.d/blockcheck.log | grep -c 'only:') = 3 ]"
check "COMMON = strategy of every domain only" "sed -n '/^\* COMMON/,\$p' /tmp/zapret2.d/blockcheck.log | grep -q 'multisplit:pos=2' && ! sed -n '/^\* COMMON/,\$p' /tmp/zapret2.d/blockcheck.log | grep -q 'only:'"

BLOCKCHECK2=/tmp/bc-long.sh $BC start x.org standard tls12 46 1 1 5 1 >/dev/null 2>&1
sleep 1
check "long run is running"       "$BC status | grep -q 'state: running'"
BLOCKCHECK2=/tmp/bc-long.sh $BC start x.org quick tls13 4 1 1 5 1 >/dev/null 2>&1; rc=$?
check "second run refused"        "[ $rc = 2 ]"
$BC abort > /tmp/bca.log 2>&1
check "abort reported"            "grep -q 'blockcheck aborted' /tmp/bca.log"
check "state aborted"             "$BC status | grep -q 'state: aborted'"
check "stub process gone"         "! pgrep -f bc-long.sh"
check "watchdog gone after abort" "[ ! -f /tmp/zapret2.d/blockcheck.wd.pid ]"
printf '#!/bin/sh\n# knows veryquick\necho "LEVEL=$SCANLEVEL PAD=$CURL_PAD PACE=$PACE"\necho "* SUMMARY"\n' > /tmp/bc-vars.sh
printf '#!/bin/sh\necho "* SUMMARY"\n' > /tmp/bc-old.sh
chmod 755 /tmp/bc-vars.sh /tmp/bc-old.sh
BLOCKCHECK2=/tmp/bc-vars.sh $BC start x.org veryquick tls13 4 1 1 5 1 20000 500 >/dev/null 2>&1
i=0; while $BC status | grep -q 'state: running' && [ $i -lt 20 ]; do sleep 1; i=$((i+1)); done
check "1.0.6 options reach blockcheck2: veryquick, CURL_PAD, PACE" "grep -q '^LEVEL=veryquick PAD=20000 PACE=500' /tmp/zapret2.d/blockcheck.log && grep -q 'request padding 20000 bytes, pace 500 ms' /tmp/zapret2.d/blockcheck.log"
check "veryquick refused with an older blockcheck2, bad padding refused" "BLOCKCHECK2=/tmp/bc-old.sh $BC start x.org veryquick tls13 4 1 1 5 1 | grep -q 'needs zapret2 1.0.6' && $BC start x.org quick tls13 4 1 1 5 1 99999999 | grep -q 'curl_pad must be'"
BLOCKCHECK2=/tmp/bc-long.sh $BC start a.test,c.test quick tls13 4 1 1 5 2 >/dev/null 2>&1
sleep 2
$BC abort >/dev/null 2>&1
check "parallel instances gone after abort" "! pgrep -f bc-long.sh"
BLOCKCHECK_LIMIT_S=3 BLOCKCHECK2=/tmp/bc-long.sh $BC start x.org quick tls13 4 1 1 5 1 >/dev/null 2>&1
sleep 9
check "time limit stops the run"  "$BC status | grep -q 'state: aborted' && grep -q 'time limit reached' /tmp/zapret2.d/blockcheck.log"
check "no stub left after the limit" "! pgrep -f bc-long.sh"
BLOCKCHECK2=/tmp/bc-quick.sh $BC start x.org quick tls13 4 1 1 5 1 >/dev/null 2>&1
i=0; while ! $BC status | grep -q finished && [ $i -lt 20 ]; do sleep 1; i=$((i+1)); done
check "watchdog removed after a normal end" "[ ! -f /tmp/zapret2.d/blockcheck.wd.pid ]"
}

sec_18()
{
echo
echo "================ [t+$(( $(date +%s) - T0 ))s] 18. diagnostics and status helpers ================"
UH=$LUCI/ui-helper.sh
sed -n '/^redirect_result()$/,/^}/p' "$DG" > /tmp/redirect-result.sh
. /tmp/redirect-result.sh
check "ordinary HTTP redirects preserve success" "redirect_result 301 https://www.site.test/a site.test | grep -qx 'OK|HTTP 301 redirect to www.site.test'"
check "cross-domain redirect alone is not DPI" "redirect_result 302 https://login.other.test/a?token=secret site.test | grep -qx 'OK|HTTP 302 external redirect to login.other.test'"
check "possible block page, no query exposed" "redirect_result 307 https://warning.rt.ru/?token=secret site.test | grep -qx 'DPI|HTTP 307 redirect to warning.rt.ru, possible block page'"
check "helper: process list, release, packages, presets" "$UH ps | grep -q PID && $UH release | grep -q DISTRIB_ && $UH pkgs | grep -q luci-app-zapret2 && [ \$($UH strats | wc -l) -ge 1 ]"
echo x > '/tmp/zapret2+nfqws2+7.log'; echo secret > /tmp/other.log
check "helper: lists only the daemon logs" "$UH logs | grep -qx '/tmp/zapret2+nfqws2+7.log' && ! $UH logs | grep -q other"
seq 1 5000 > '/tmp/zapret2+nfqws2+8.log'
check "helper: tail = line count, then the last n lines; only the pages' files" "[ \"\$($UH tail '/tmp/zapret2+nfqws2+8.log' 3 | tr '\n' ' ')\" = '5000 4998 4999 5000 ' ] && ! $UH tail /tmp/other.log 3 >/dev/null 2>&1 && ! $UH tail '/tmp/zapret2+nfqws2+8.log' x >/dev/null 2>&1 && [ -z \"\$($UH tail /tmp/zapret2.d/none.log 3)\" ]"
rm -f '/tmp/zapret2+nfqws2+8.log'
echo 0 > /tmp/zapret2.d/x.rc
check "helper: reads and removes only the pages' scratch files" "[ \"\$($UH cat /tmp/zapret2.d/x.rc)\" = 0 ] && ! $UH cat /etc/shadow >/dev/null 2>&1 && ! $UH cat /tmp/other.log >/dev/null 2>&1 && ! $UH cat /tmp/zapret2/../../etc/shadow >/dev/null 2>&1 && ! $UH rm /tmp/other.log 2>/dev/null && [ -f /tmp/other.log ] && $UH rm /tmp/zapret2.d/x.rc '/tmp/zapret2+nfqws2+7.log' && [ ! -e /tmp/zapret2.d/x.rc ]"
HF=/opt/zapret2/ipset/zapret-hosts-user.txt
cp $HF /tmp/hf.saved 2>/dev/null
$UH put $HF new "one.example.com
it's \$HOME \`id\` \"q\"
" && $UH put $HF append 'two.example.com
' && $UH commit $HF 644
check "helper: a list is written as given (quotes, \$ and backticks are text), in pieces, then put in place" "[ \"\$(sed -n 1p $HF)\" = one.example.com ] && grep -qxF \"it's \\\$HOME \\\`id\\\` \\\"q\\\"\" $HF && [ \"\$(tail -n 1 $HF)\" = two.example.com ] && [ ! -e $HF.tmp ] && [ \"\$(ls -l $HF | cut -c1-10)\" = -rw-r--r-- ]"
check "helper: writes only lists and custom.d scripts" "! $UH put /etc/passwd new x 2>/dev/null && ! $UH put /opt/zapret2/config new x 2>/dev/null && ! $UH put /opt/zapret2/ipset/../config new x 2>/dev/null && ! $UH put /opt/zapret2/ipset/sub/x new x 2>/dev/null && ! $UH commit /opt/zapret2/config 2>/dev/null && ! $UH put $HF new x 2>/dev/null <&- ; $UH drop $HF; [ ! -e $HF.tmp ] && ! grep -q '^x\$' /opt/zapret2/config"
$UH put /opt/zapret2/init.d/openwrt/custom.d/60-script.sh new '# test
' && $UH commit /opt/zapret2/init.d/openwrt/custom.d/60-script.sh 644
check "helper: a custom.d script can be saved; odd modes and unknown actions refused" "[ -f /opt/zapret2/init.d/openwrt/custom.d/60-script.sh ] && $UH put $HF new x && ! $UH commit $HF 4755 2>/dev/null && [ ! -e $HF.tmp ] && ! $UH sh -c id >/dev/null 2>&1 && ! $UH >/dev/null 2>&1"
rm -f /opt/zapret2/init.d/openwrt/custom.d/60-script.sh /tmp/other.log; cp /tmp/hf.saved $HF 2>/dev/null
check "ACL: the pages cannot run a shell or system tools, nor write the crontab" "! grep -qE 'busybox|/bin/cat|/bin/ps|/usr/bin/find|/usr/bin/apk|/bin/opkg|crontabs' /usr/share/rpcd/acl.d/luci-app-zapret2.json /usr/share/rpcd/acl.d/luci-app-zapret2-tools.json && grep -q 'ui-helper.sh' /usr/share/rpcd/acl.d/luci-app-zapret2.json"
$LUCI/script-exec.sh /tmp/zapret2.d/se.log /bin/sh -c 'touch /tmp/se-pwned' >/dev/null 2>&1; rc=$?
check "script-exec: only the helper scripts, only /tmp/zapret2* logs" "[ $rc = 73 ] && [ ! -e /tmp/se-pwned ] && ! $LUCI/script-exec.sh /etc/passwd $LUCI/status-info.sh >/dev/null 2>&1"
$LUCI/script-exec.sh /tmp/zapret2.d/se.log $LUCI/status-info.sh >/dev/null 2>&1; rc=$?
i=0; while [ ! -s /tmp/zapret2.d/se.log.rc ] && [ $i -lt 20 ]; do sleep 1; i=$((i+1)); done
check "script-exec: a helper script still runs" "[ $rc = 0 ] && [ \"\$(cat /tmp/zapret2.d/se.log.rc)\" = 0 ]"
check "ACL: no direct write to the config root sources, the lists or custom.d" "! grep -qE '\"/opt/zapret2/(config|ipset/\\*|init.d/openwrt/custom.d/\\*)\": \\[ \"write\" \\]' /usr/share/rpcd/acl.d/luci-app-zapret2.json"
check "the views call none of them either" "! grep -lE \"'/bin/|'/usr/bin/\" /www/luci-static/resources/view/zapret2/*.js"
check "ACL: no ubus setInitAction, the views run /etc/init.d/zapret2 instead" "! grep -q setInitAction /usr/share/rpcd/acl.d/luci-app-zapret2.json && ! grep -q \"method: 'setInitAction'\" /www/luci-static/resources/view/zapret2/tools.js && grep -q 'fs.exec(this.execPath' /www/luci-static/resources/view/zapret2/tools.js"
$LUCI/diag.sh sites 'bad domain;' >/dev/null 2>&1; rc=$?
check "diag rejects bad domains"  "[ $rc = 2 ]"
$LUCI/diag.sh nosuchmode >/dev/null 2>&1; rc=$?
check "diag rejects bad mode"     "[ $rc = 2 ]"
# Feed multiple answers to a shell inheriting ignored SIGPIPE, as with rpcd.
(
	trap '' PIPE
	WORK=$(mktemp -d)
	DOH_LIST=fixture; DOT_LIST=
	sed -n '/^dns_ways()$/,/^}/p' "$LUCI/diag.sh" > "$WORK/ways"
	. "$WORK/ways"
	resolve_doh() { echo 1.1.1.1; sleep 1; echo 1.0.0.1; }
	dns_ways > "$WORK/log" 2>&1
	grep -qx '#dnsdoh|fixture|ok' "$WORK/log" && ! grep -qi 'broken pipe' "$WORK/log" &&
		grep -qx 1.0.0.1 "$WORK/doh.fixture" || exit 1
	. "$LUCI/dns-monitor.sh"
	sed "s@/etc/dnsproxy/provider@$WORK/provider@g" "$LUCI/gl-dns.sh" > "$WORK/gl"
	. "$WORK/gl"
	mkdir "$WORK/provider"
	echo '{"provider":"test","server_list":[{"name":"Family","url_doh":"https://family.example.net/dns-query","address":["1.1.1.3"]},{"name":"Standard","url_doh":"https://dns.example.net/dns-query","url_dot":"tls://dns.example.net","address":["1.1.1.1"]}]}' > "$WORK/provider/public"
	echo '{"provider":"bad","server_list":[{"name":"Default","url_doh":"https://bad.example.net/private?token=hidden","url_dot":"tls://bad.example.net","address":["127.0.0.1"]}]}' > "$WORK/provider/local"
	gl_catalog > "$WORK/candidates"
	[ "$(wc -l < "$WORK/candidates")" = 2 ] || exit 1
	printf '%s\n' 'ordinary.org|ok' 'proxy.org|fakeip' 'wrong.org|spoof' 'empty.org|nodns' > "$WORK/check"
	probe_doh() { [ "$i" != 2 ]; }
	probe_dot() { return 0; }
	gl_recommend "$WORK/check" > "$WORK/output"
	grep -q '^GL-DNS|3|[0-9]*|3|dot|test|Standard|tls://dns.example.net|1.1.1.1$' "$WORK/output" &&
		grep -q 'sample 2: wrong.org' "$WORK/output" && ! grep -Eq 'proxy.org|hidden|family.example' "$WORK/output" || exit 1
	probe_doh() { return 1; }; probe_dot() { return 1; }
	gl_recommend "$WORK/check" > "$WORK/output"
	grep -qx 'GL-DNS|failed' "$WORK/output" || exit 1
	DNS_PACKET=$WORK/question.1
	DNS_QUESTION=$(hexdump -v -e '1/1 "%02x"' "$DNS_PACKET" | cut -c25-)
	for ip in '\001\001\001\001' '\012\000\000\001' '\306\022\000\001'; do
		{ printf '\000\001\201\200\000\001\000\001\000\000\000\000'
		  dd if="$DNS_PACKET" bs=1 skip=12 2>/dev/null
		  printf '\300\014\000\001\000\001\000\000\000\074\000\004%b' "$ip"
		} > "$WORK/answer"
		if valid_answer "$WORK/answer"; then [ "$ip" = '\001\001\001\001' ] || exit 1
		else [ "$ip" != '\001\001\001\001' ] || exit 1; fi
	done
	rm -rf "$WORK"
) && ok "GL DNS: multiple addresses, profile choice, DNS validation and no stale winner" || bad "GL DNS recommendation"
$LUCI/diag.sh sites nonexistent.invalid > /tmp/dg.log 2>&1; rc=$?
sed 's/^/    /' /tmp/dg.log | head -n 8
check "diag sites runs to the end" "[ $rc = 0 ] && grep -q 'summary' /tmp/dg.log"
check "missing DNS answer classified" "grep -q 'RESULT NODNS\|=> NODNS' /tmp/dg.log"
check "diag: silence after TCP is a TLS timeout, cause unknown" "DIAG_TEST=1 DIAG_TMO=3 $LUCI/diag.sh _probe silent.test $STUB_SILENT | grep -q '^TLS|'"
echo 2 > /tmp/pdrop; PD2=$(DIAG_TEST=1 DIAG_TMO=3 DIAG_PROBE_DROP=/tmp/pdrop $LUCI/diag.sh _probe at1.test 127.0.0.1); echo 3 > /tmp/pdrop; PD3=$(DIAG_TEST=1 DIAG_TMO=3 DIAG_PROBE_DROP=/tmp/pdrop $LUCI/diag.sh _probe at1.test 127.0.0.1); rm -f /tmp/pdrop
check "diag: a connection that got no answer is tried twice more - two lost tries are not called a blocked address, three are" "[ -n '$PD2' ] && ! echo '$PD2' | grep -q 'connect timeout' && echo '$PD3' | grep -q '^IPBLOCK|TCP connect timeout'"
check "diag: a refused connection is a TCP failure" "DIAG_TEST=1 DIAG_TMO=3 $LUCI/diag.sh _probe hard.test $STUB_HARD | grep -q '^IPBLOCK|'"
$LUCI/diag.sh dns nonexistent.invalid > /tmp/dg2.log 2>&1; rc=$?
check "diag dns runs"             "[ $rc = 0 ] && grep -q 'DoH cloudflare' /tmp/dg2.log"
$LUCI/status-info.sh > /tmp/si.log 2>&1; rc=$?
printf '%s\n' 'Proto Recv-Q Send-Q Local Address Foreign Address State PID/Program name' 'udp        0      0 0.0.0.0:53   0.0.0.0:*   900/dnsmasq' 'udp        0      0 127.0.0.1:5453   0.0.0.0:*   1234/dnsproxy' > /tmp/ns.txt; : > /tmp/podkop.cfg
cat > /tmp/pk-uci.sh <<'PKEOF'
#!/bin/sh
case "$3" in *dns_type) cat /tmp/pk.type ;; *dns_server) cat /tmp/pk.srv ;; esac
PKEOF
cat > /tmp/pk-ns.sh <<'PKEOF'
#!/bin/sh
echo "$*" > /tmp/pk.asked
[ -f /tmp/pk.alive ] && printf 'Server: x\nName:\texample.com\nAddress: 93.184.216.34\n'
PKEOF
printf '%s\n' '#!/bin/sh' 'cat /tmp/pk.code' > /tmp/pk-curl.sh
chmod +x /tmp/pk-uci.sh /tmp/pk-ns.sh /tmp/pk-curl.sh
PKS() { echo "$1" > /tmp/pk.type; echo "$2" > /tmp/pk.srv; echo "${3:-000}" > /tmp/pk.code; rm -f /tmp/pk.chk; STATUS_PODKOP=/tmp/podkop.cfg STATUS_PODKOP_CACHE=/tmp/pk.chk STATUS_UCI=/tmp/pk-uci.sh STATUS_NSLOOKUP=/tmp/pk-ns.sh STATUS_CURL=/tmp/pk-curl.sh STATUS_NETSTAT='cat /tmp/ns.txt' $LUCI/status-info.sh | grep '^PODKOP='; }
: > /tmp/pk.alive; PK1=$(PKS udp 127.0.0.1:5453); PK1A=$(cat /tmp/pk.asked); rm -f /tmp/pk.alive; PK2=$(PKS udp 127.0.0.1:5453)
check "DNS for Podkop: nothing set = the router's own encrypted DNS is named; a local server is asked on its port (answers = correct, silent = no answer)" "[ \"\$(PKS '' '')\" = 'PODKOP=-|-|127.0.0.1:5453|dnsproxy|unset' ] && [ '$PK1' = 'PODKOP=udp|127.0.0.1:5453|127.0.0.1:5453|dnsproxy|ok' ] && [ '$PK1A' = '-port=5453 -timeout=2 example.com 127.0.0.1' ] && [ '$PK2' = 'PODKOP=udp|127.0.0.1:5453|127.0.0.1:5453|dnsproxy|noanswer' ]"
check "DNS for Podkop: plain DNS from an outside server is named wrong without a query; DoH is asked over HTTPS (200 = correct), DoT is not checked; the verdict is cached; without Podkop nothing" "[ \"\$(PKS udp 8.8.8.8)\" = 'PODKOP=udp|8.8.8.8|127.0.0.1:5453|dnsproxy|plain' ] && [ \"\$(PKS doh dns.google 200)\" = 'PODKOP=doh|dns.google|127.0.0.1:5453|dnsproxy|ok' ] && [ \"\$(PKS doh dns.google 503)\" = 'PODKOP=doh|dns.google|127.0.0.1:5453|dnsproxy|noanswer' ] && [ \"\$(PKS dot 1.1.1.1)\" = 'PODKOP=dot|1.1.1.1|127.0.0.1:5453|dnsproxy|untested' ] && grep -qx 'dot|1.1.1.1|untested' /tmp/pk.chk && ! STATUS_PODKOP=/tmp/none $LUCI/status-info.sh | grep -q '^PODKOP='"
printf '%s
' 'Proto Recv-Q Send-Q Local Address Foreign Address State' 'udp        0      0 0.0.0.0:53   0.0.0.0:*' 'udp        0      0 127.0.0.1:5453   0.0.0.0:*' > /tmp/ns2.txt
printf '%s
' '#!/bin/sh' '[ "$1" = dnsproxy ]' > /tmp/pk-pidof.sh; chmod +x /tmp/pk-pidof.sh
PKN() { echo "$1" > /tmp/pk.type; echo "$2" > /tmp/pk.srv; rm -f /tmp/pk.chk; STATUS_PODKOP=/tmp/podkop.cfg STATUS_PODKOP_CACHE=/tmp/pk.chk STATUS_UCI=/tmp/pk-uci.sh STATUS_NSLOOKUP=/tmp/pk-ns.sh STATUS_PIDOF=/tmp/pk-pidof.sh STATUS_NETSTAT='cat /tmp/ns2.txt' $LUCI/status-info.sh | grep '^PODKOP='; }
: > /tmp/pk.alive; PN1=$(PKN '' ''); PN2=$(PKN udp 127.0.0.1:5453); rm -f /tmp/pk.alive; PN3=$(PKN '' '')
check "DNS for Podkop: a netstat that names no program - the running encrypted DNS is found by asking the local ports, or taken from the address Podkop has when it answers" "[ '$PN1' = 'PODKOP=-|-|127.0.0.1:5453|dnsproxy|unset' ] && [ '$PN2' = 'PODKOP=udp|127.0.0.1:5453|127.0.0.1:5453|dnsproxy|ok' ] && [ '$PN3' = 'PODKOP=-|-|||unset' ]"
sed 's/^/    /' /tmp/si.log
check "status-info rc=0"          "[ $rc = 0 ]"
check "binary version reported"   "grep -q '^NFQWS2_VERSION=.*v' /tmp/si.log"
check "safe-apply state reported" "grep -q '^SAFE_APPLY=idle' /tmp/si.log"
cur=$( head -n 1 /opt/zapret2/.zapret2-version 2>/dev/null | tr -d ' \r\n' )
printf 'Latest release tag: v9.9.9\nCurrent installed version: 0.0.1\nRESULT: (L) You have an older version installed than the one on GitHub!\n' > /tmp/zapret2.d/latest.txt
$LUCI/status-info.sh > /tmp/si2.log 2>&1
check "cached update check of another installed version dropped" "[ -n \"$cur\" ] && ! grep -q '^LATEST_CMP=L' /tmp/si2.log && [ ! -e /tmp/zapret2.d/latest.txt ]"
printf 'Latest release tag: v9.9.9\nCurrent installed version: %s\nRESULT: (L) You have an older version installed than the one on GitHub!\n' "$cur" > /tmp/zapret2.d/latest.txt
$LUCI/status-info.sh > /tmp/si3.log 2>&1
check "...kept for the version installed now" "grep -q '^LATEST_CMP=L' /tmp/si3.log"
rm -f /tmp/zapret2.d/latest.txt
}

sec_19()
{
echo
echo "================ [t+$(( $(date +%s) - T0 ))s] 19. automatic strategy selection (autotune.sh, real test nfqws2) ================"
fx_env; fx_at
uci set zapret2.config.NFQWS2_OPT="$ATOPT"; uci commit zapret2
$LUCI/safe-apply.sh apply 0 sync >/dev/null 2>&1
check "test config applied"       "grep -q 'name=discord_tls' /opt/zapret2/config"
LT=$LUCI/lite.sh; rm -rf /tmp/lited; mkdir -p /tmp/lited
printf '%s\n' '#!/bin/sh' '[ "$1" != flibusta.is ]' > /tmp/lt-probe.sh; chmod 755 /tmp/lt-probe.sh
export LITE_DIR=/tmp/lited LITE_ST=/tmp/lite.st LITE_LOG=/tmp/lite.log LITE_VOICE=0 LITE_FG=1 LITE_NOWAIT=1 LITE_PROBE=/tmp/lt-probe.sh
cat > /tmp/lt-repair.sh <<'FIXEOF'
#!/bin/sh
if [ "$1" = fix ]; then
    [ "$2" = ipv6 ] && [ "$RESULT" != failed ]
    exit $?
fi
echo '@warn|other|kmod'
[ "$RESULT" = remains ] && echo '@warn|ipv6|ipv6'
[ "$RESULT" = unchecked ] && exit 1
echo '### done'
FIXEOF
chmod 755 /tmp/lt-repair.sh
mkdir -p /tmp/zapret2.d
for outcome in done remains unchecked failed; do
    RESULT=$outcome LITE_REPAIR=1 LITE_DIAG=/tmp/lt-repair.sh $LT _repair ipv6 || :
    check "lite repair $outcome" "grep -Fq 'repair|ipv6|$outcome|' /tmp/zapret2.d/lite.repair"
    check "lite repair keeps other warnings" "grep -Fq '@warn|other|kmod' /tmp/lited/lite.health"
done
rm -f /tmp/zapret2.d/lite.repair /tmp/lt-repair.sh /tmp/lited/lite.health
cat > /tmp/lited/lite.res <<'LTEOF'
#open|tls|x.test
tls|0|6|0|baseline|--payload=tls_client_hello --lua-desync=pass
tls|6|6|100|catalog|--payload=tls_client_hello --lua-desync=multisplit:pos=2
tls|6|6|120|catalog|--payload=tls_client_hello --lua-desync=multisplit:pos=1
google|5|5|90|catalog|--payload=tls_client_hello --lua-desync=multidisorder:pos=1
quic|0|3|0|catalog|--payload=quic_initial --lua-desync=fake:blob=fake_default_quic
LTEOF
printf '%s\n' 'tls|1' 'google|1' > /tmp/lited/lite.pos
$LT _on
LS1=$($LT status | grep '^profile|' | cut -d'|' -f1-4 | tr '\n' ' ')
$LT next sites > /tmp/lt1.log 2>&1; rc1=$?
LA1=$($AT actions | sed -n 's/^tls|//p'); LG1=$($LT status | grep '^profile|google|' | cut -d'|' -f1-4)
LS2=$($LT status | grep '^profile|tls|' | cut -d'|' -f1-4); LV=$($LT status | grep '^verify|' | cut -d'|' -f3-)
$LT save tls; saved=$?
$LT next sites > /tmp/lt2.log 2>&1; rc2=$?
wrap=$($LT status | grep '^profile|tls|' | cut -d'|' -f3)
$LT prev tls >/dev/null; back=$($LT status | grep '^profile|tls|' | cut -d'|' -f3)
$LT pick tls 1 >/dev/null; pick=$($LT status | grep '^profile|tls|' | cut -d'|' -f3)
$LT stable tls >/dev/null; restored=$?
check "Lite mode: saved results wrap in both directions, explicit choice and stable restore" "[ '$LS1' = 'profile|tls|1|2 profile|google|1|1 profile|quic|0|0 profile|vtls|0|0 ' ] && [ $rc1 = 0 ] && grep -qx applied /tmp/lt1.log && echo '$LA1' | grep -q 'multisplit:pos=1' && [ '$LS2' = 'profile|tls|2|2' ] && [ $rc2 = 0 ] && [ '$wrap:$back:$pick:$saved:$restored' = '1:2:1:0:0' ] && grep -q 'multisplit:pos=1' /opt/zapret2/config"
$LT pick tls 99 >/dev/null; invalid=$?
sed -i 's/^tls|6|6|100|/tls|1|6|100|/' /tmp/lited/lite.res
$LT next tls >/dev/null; weak=$?
check "Lite mode: invalid choice refused, partial result only selectable explicitly" "[ $invalid = 2 ] && [ $weak = 4 ] && $LT choices tls | grep -q '^1|partial|'"
check "Lite mode: only the part that was named moves (other sites = the general profile, Google stays); the sites are checked after the change and the one that does not open is named" "[ '$LG1' = 'profile|google|1|1' ] && echo '$LV' | grep -qE '^[0-9]+\|[0-9]+\|flibusta.is\$'"
LM1=$($LT status | grep '^lite|')
LOPT=$(uci -q get zapret2.config.NFQWS2_OPT)
uci set zapret2.config.NFQWS2_OPT="$(echo "$LOPT" | sed 's/multisplit:pos=1/multisplit:pos=3/')"; uci commit zapret2
LM2=$($LT status | grep '^lite|' | cut -d'|' -f1,2,4); $LT next all > /tmp/lt4.log 2>&1; rc6=$?
$LT next google >/dev/null; independent=$?
$LT resume tls; resumed=$($LT status | grep '^lite|')
check "Lite mode: other profile not locked and resume needs no scan" "[ $independent = 4 ] && [ '$resumed' = 'lite|on' ] && [ -s /tmp/lited/lite.res ]"
LM3=$($LT status | grep '^lite|')
echo "tls|2" > /tmp/lited/lite.pos
rm -f /tmp/lited/lite.on /tmp/lited/lite.off; LM6=$($LT status | grep '^lite|' | cut -d'|' -f1,2,4)
uci set zapret2.config.NFQWS2_OPT="$LOPT"; uci commit zapret2
$LT _on; LM4=$($LT status | grep '^lite|')
if [ -f /etc/zapret2-luci/fastfail.byhand ]; then mv /etc/zapret2-luci/fastfail.byhand /tmp/byhand.keep; else : > /etc/zapret2-luci/fastfail.byhand; fi
LM5=$($LT status | grep '^lite|' | cut -d'|' -f1,2,4)
if [ -f /tmp/byhand.keep ]; then mv /tmp/byhand.keep /etc/zapret2-luci/fastfail.byhand; else rm -f /etc/zapret2-luci/fastfail.byhand; fi
$LT _on
echo "    Lite mode: after its own change '$LM1'; a strategy changed outside '$LM2' (next: rc $rc6), later '$LM3'; no record and the config differs '$LM6'; set up again '$LM4'; a YouTube switch changed outside '$LM5'"
check "Lite mode is on after its own change and goes off when a strategy of its profiles is changed outside it: the status says what changed, 'next' is refused, resume keeps the saved selection" "[ '$LM1' = 'lite|on' ] && echo '$LM2' | grep -q '^lite|off|.*tls' && [ $rc6 = 6 ] && grep -q 'Lite mode is off' /tmp/lt4.log && [ '$LM3' = 'lite|on' ] && [ '$LM4' = 'lite|on' ]"
check "Lite mode: a YouTube switch changed outside it switches it off too; a router that ran Lite before this build is judged by whether its strategies are still the chosen ones" "[ '$LM5' = 'lite|off|youtube' ] && echo '$LM6' | grep -q '^lite|off|.*tls'"
LK=$($AT actions | sed -n 's/^tls|//p' | tr -s ' ')
lk() { printf '%s\n' "tls|0|6|0|baseline|--payload=tls_client_hello --lua-desync=pass" "tls|6|6|$1|catalog|--payload=tls_client_hello --lua-desync=multisplit:pos=7" "tls|${4:-6}|6|$2|current|$LK" "google|5|5|90|catalog|--payload=tls_client_hello --lua-desync=multidisorder:pos=1" ${3:+"$3"} > /tmp/lited/lite.res; }
lk 100 110; K1=$($LT _keep tls); K1R=$(awk -F'|' '$1 == "tls" && $5 != "baseline" { print $5; exit }' /tmp/lited/lite.res)
lk 100 200; K2=$($LT _keep tls)
lk 100 110 "#sites|tls|2|2|--payload=tls_client_hello --lua-desync=multisplit:pos=7"; K3=$($LT _keep tls)
lk 100 110 "#hardmix|tls|28|30|28|300|500|9|1|0.0107|cand|--payload=tls_client_hello --lua-desync=multisplit:pos=7"; K4=$($LT _keep tls)
lk 100 110 "#hardmix|tls|28|30|28|300|500|2|1|0.5000|cand|--payload=tls_client_hello --lua-desync=multisplit:pos=7"; K5=$($LT _keep tls)
lk 100 110 "#hardmix|tls|30|30|30|300|100|0|0|1.0000|cand|--payload=tls_client_hello --lua-desync=multisplit:pos=7" 5; echo "#hardmix|tls|30|30|30|300|100|0|0|1.0000|current|$LK" >> /tmp/lited/lite.res; K6=$($LT _keep tls)
echo "    keep the one in use: as good $K1 ($K1R first), 2x slower $K2, fewer sites $K3, side by side lost $K4, side by side luck $K5, one miss of the one in use with side by side equal $K6"
check "Lite mode: the strategy in use stays when the best found is not clearly better (same sites, not 20 % faster, no clear side by side win) and is moved to the top, so 'next' gives the best found" "[ '$K1' = kept ] && [ '$K1R' = current ] && [ '$K2' = first ] && [ '$K3' = first ] && [ '$K4' = first ] && [ '$K5' = kept ]"
check "Lite mode: when both were side by side, a more reliable result wins even with a tied side by side check" "[ '$K6' = first ]"
$LT next nosuch > /dev/null 2>&1; rc3=$?
$LT add 'not a site' > /tmp/lt3.log 2>&1; rc5=$?
( . $LUCI/comfunc.sh; LITE_SITES=/tmp/lited/lite.sites; : ) ; echo 'my.site.test' > /tmp/lited/lite.sites
LSI=$($LT status | grep '^sites|')
$LT forget > /dev/null 2>&1
check "Lite mode: an unknown part and a name that is not a site are refused; an added site is listed and can be forgotten" "[ $rc3 = 2 ] && [ $rc5 = 2 ] && [ '$LSI' = 'sites|my.site.test' ] && [ ! -f /tmp/lited/lite.sites ] && $LT status | grep -qx 'run|idle'"
rm -f /tmp/lited/lite.res; $LT next all > /dev/null 2>&1; rc4=$?
check "Lite mode: 'next' before any run is refused" "[ $rc4 = 1 ]"
unset LITE_DIR LITE_ST LITE_LOG LITE_VOICE LITE_FG LITE_NOWAIT LITE_PROBE; rm -rf /tmp/lited /tmp/lite.st /tmp/lite.log /tmp/lt-probe.sh
uci set zapret2.config.NFQWS2_OPT="$ATOPT"; uci commit zapret2; $LUCI/safe-apply.sh apply 0 sync >/dev/null 2>&1
# The stock preset lacks a Google profile and the Google list starts empty.
(
	. "$LUCI/comfunc.sh"
	eval "$(sed -n '/^opt_tool()$/,/^}/p' "$AT")"
	ZAPRET_BASE=/tmp/fresh-google
	mkdir -p "$ZAPRET_BASE/ipset"
	list=$ZAPRET_BASE/ipset/zapret-hosts-google.txt
	: > "$list"
	base='--filter-tcp=443 --filter-l7=tls <HOSTLIST> --lua-desync=pass --new --filter-udp=443 --lua-desync=pass'
	echo "$base" | opt_tool actions google >/dev/null || exit 1
	echo "$base" | opt_tool split google | grep -q -- '--hostlist-domains=youtube.com,.*googlevideo.com' || exit 1
	general="--filter-tcp=443 --filter-l7=tls --lua-desync=pass"
	google="--name=google_tls --filter-tcp=443 --filter-l7=tls --lua-desync=pass"
	[ "$(echo "$general --new $google" | opt_tool check-order -)" = 1 ] || exit 1
	[ -z "$(echo "$google --new $general" | opt_tool check-order -)" ] || exit 1
	result=$(echo "$base" | opt_tool render google --lua-desync=multisplit:pos=2)
	echo "$result" | grep -q -- '--hostlist-exclude=.* --lua-desync=multisplit:pos=2 --new' || exit 1
	echo "$result" | grep -qF '<HOSTLIST> --lua-desync=pass' || exit 1
	[ "$(echo "$result" | opt_tool render google --lua-desync=pass | grep -c -- '--name=google_tls')" = 1 ] || exit 1
	echo youtube.com > "$list"
	echo "$base" | opt_tool split google | grep -qF -- "--hostlist=$list"
) && ok "Google profile created once on clean TLS preset, custom list respected" || bad "Google profile on clean preset"
$AT render tls '--payload=tls_client_hello --lua-desync=tcpseg:pos=0,-1' > /tmp/at-r1.txt 2>&1; rc=$?
sed 's/^/    /' /tmp/at-r1.txt | cut -c1-140
check "render rc=0"               "[ $rc = 0 ]"
check "general TLS profile replaced" "grep 'hostlist-exclude' /tmp/at-r1.txt | grep -q 'tcpseg:pos=0,-1' && ! grep -q fakedsplit /tmp/at-r1.txt"
check "google profile untouched"  "grep 'google' /tmp/at-r1.txt | grep -q 'multidisorder:pos=1,midsld'"
check "discord profile untouched" "grep -q 'discord.media --payload=tls_client_hello --lua-desync=multisplit' /tmp/at-r1.txt"
check "filters kept"              "grep -q '^--filter-tcp=443 --filter-l7=tls --hostlist-exclude' /tmp/at-r1.txt"
check "profile count kept"        "[ \$(grep -c -- '--new' /tmp/at-r1.txt) = 3 ]"
$AT render google '--payload=tls_client_hello --lua-desync=multisplit:pos=2' config | grep 'google' | grep -q 'multisplit:pos=2'
check "render google from config" "[ $? = 0 ]"
OPT_BARE=1 $AT render tls '--payload=tls_client_hello --lua-desync=pass' > /tmp/at-rb.txt 2>&1; rc=$?
sed 's/^/    bare: /' /tmp/at-rb.txt | cut -c1-140
check "the baseline (no bypass) is bare: every profile, not only the measured one, has pass and nothing else - a domain an earlier profile catches is not opened by its strategy" "[ $rc = 0 ] && ! grep -q 'lua-desync=[a-oq-z]' /tmp/at-rb.txt && [ \$(grep -c -- '--lua-desync=pass' /tmp/at-rb.txt) = 4 ] && grep 'google' /tmp/at-rb.txt | grep -q -e '--lua-desync=pass' && [ \$(grep -c -- '--new' /tmp/at-rb.txt) = 3 ] && grep -q 'discord.media' /tmp/at-rb.txt"
$AT render quic '--payload=quic_initial --lua-desync=fake:blob=fake_default_quic:repeats=11' | grep -q 'repeats=11'
check "render quic"               "[ $? = 0 ]"
$AT apply tls '--payload=tls_client_hello --lua-desync=tcpseg:pos=0,-1' > /tmp/at-ap.log 2>&1; rc=$?
check "apply: the strategy is in UCI and in the config after one call, the other profiles as they were" "[ $rc = 0 ] && grep -q '^reload: ' /tmp/at-ap.log && grep 'hostlist-exclude' /opt/zapret2/config | grep -q 'tcpseg:pos=0,-1' && uci -q get zapret2.config.NFQWS2_OPT | grep 'google' | grep -q 'multidisorder:pos=1,midsld' && uci -q get zapret2.config.NFQWS2_OPT | grep -q 'tcpseg:pos=0,-1'"
$AT apply tls '--payload=tls_client_hello --lua-desync=nosuchfunc' > /tmp/at-ap2.log 2>&1; rc=$?
check "apply: a strategy nfqws2 refuses leaves everything as it was" "[ $rc != 0 ] && uci -q get zapret2.config.NFQWS2_OPT | grep -q 'tcpseg:pos=0,-1' && ! grep -q nosuchfunc /opt/zapret2/config"
check "apply: bad profile or characters refused" "! $AT apply udp x >/dev/null 2>&1 && ! $AT apply tls '--lua-desync=x;reboot' >/dev/null 2>&1"
uci set zapret2.config.NFQWS2_OPT="$ATOPT"; uci commit zapret2; $LUCI/safe-apply.sh apply 0 sync >/dev/null 2>&1
$AT render tls '--lua-desync=x;reboot' >/dev/null 2>&1; rc=$?
check "bad characters rejected"   "[ $rc = 2 ]"
$AT render udp 'x' >/dev/null 2>&1; rc=$?
check "bad profile rejected"      "[ $rc = 2 ]"
for bad in "tls,web rutracker.org - - quick 2 60 2 catalog" "tls a;b - - quick 2 60 2 catalog" "tls - - - quick 2 60 2 catalog" \
           "tls rutracker.org - - slow 2 60 2 catalog" "tls rutracker.org - - quick 9 60 2 catalog" "tls rutracker.org - - quick 2 5 2 catalog" \
           "tls rutracker.org - - quick 2 60 7 catalog" "tls rutracker.org - - quick 2 60 2 web" "tls rutracker.org - - quick 2 60 2"; do
	$AT start $bad >/dev/null 2>&1
	check "start rejected: $bad" "[ $? = 2 ]"
done
mkdir -p /tmp/nofq
printf '#!/bin/sh\nif [ "$1" = -f ]; then if [ "$2" = - ]; then t=$(cat); else t=$(cat "$2"); fi; case "$t" in *"queue num"*) echo "Error: No such file or directory" >&2; exit 1 ;; esac; printf "%%s\\n" "$t" | /usr/sbin/nft -f -; exit $?; fi\nexec /usr/sbin/nft "$@"\n' > /tmp/nofq/nft; chmod 755 /tmp/nofq/nft
PATH=/tmp/nofq:$PATH $AT start tls rutracker.org - - quick 2 0 1 catalog > /tmp/nofq.at 2>&1; rc=$?
PATH=/tmp/nofq:$PATH $DG health > /tmp/nofq.dg 2>&1
check "no NFQUEUE in the kernel: the selection refuses at once and names kmod-nft-queue, health says it" "[ $rc != 0 ] && grep -q 'install the package kmod-nft-queue' /tmp/nofq.at && ! $AT status | grep -q 'state: running' && grep -q '^@crit|nokmod|kmod' /tmp/nofq.dg && ! nft list table inet zapret2_qprobe >/dev/null 2>&1"
$AT _job tls rutracker.org - - quick 2 2 >/dev/null 2>&1; rc=$?
sh -c ". $LUCI/comfunc.sh; bc_list_make /tmp/bclist.made" >/dev/null 2>&1
bcl=$( sh -c ". $LUCI/comfunc.sh; bc_list" )
check "blockcheck2's list shipped for this zapret2 release, SIMULATE makes the same" "[ -s \"$bcl\" ] && cmp -s /tmp/bclist.made $bcl && [ \$(grep -c '^tls|' $bcl) -gt 9000 ] && [ \$(grep -c '^quic|' $bcl) -gt 5 ] && ! grep -qE 'lua-desync=(syndata|oob|wssize)' $bcl"
check "levels: quick = one per technique, all = the whole list" "$AT count blockcheck | grep -qE '^quick\|[1-9][0-9]\|[0-9]+$' && $AT count blockcheck | grep -qE '^force\|9[0-9]{3}\|[0-9]+$'"
check "level counts kept in /tmp until a list changes (the page asks on every open)" "$AT count blockcheck > /tmp/cnt1 && f=\$(ls /tmp/zapret2.d/at-count.* | head -n 1) && [ -s \"\$f\" ] && cmp -s /tmp/cnt1 \"\$f\""
check "list made with no nft table of blockcheck2 left" "! nft list tables | grep -q blockcheck"
check "internal job verb not callable directly" "[ $rc = 2 ]"

cat > /tmp/at-bclist.txt <<'EOS'
tls|--payload=tls_client_hello --lua-desync=multisplit:pos=2
tls|--payload=tls_client_hello --lua-desync=nosuchfunc
tls|--lua-desync=drop
EOS
cat > /tmp/at-probe-slow.sh <<'EOS'
#!/bin/sh
sleep 120
echo fail
EOS
chmod 755 /tmp/at-probe-slow.sh
cp /etc/hosts /tmp/hosts.saved
echo "$STUB_IP at1.test at2.test stall.test" >> /etc/hosts
cp $GL /tmp/google.saved 2>/dev/null
printf '%s\n' youtube.com googlevideo.com > $GL
check "https stub reachable" "curl -sk -o /dev/null --max-time 3 https://at1.test/"
SUMA=$(cfgsum)
AUTOTUNE_BROWSER=0 AUTOTUNE_1620_HOSTS='at1.test stall.test' AUTOTUNE_BC_LIST=/tmp/at-bclist.txt AUTOTUNE_RESTART=true AUTOTUNE_CURL_OPT=-k AUTOTUNE_NFQ_DEBUG=1 \
	$AT start tls at1.test,at2.test - - quick 2 60 6 blockcheck > /tmp/at-s.log 2>&1; rc=$?
check "run started"               "[ $rc = 0 ]"
i=0; while ! $AT status | grep -q 'state: finished' && [ $i -lt 300 ]; do sleep 1; i=$((i+1)); done
sleep 1; check "selection: its pid file is gone when the job has ended (a later process with the same number is not taken for a running selection)" "[ ! -f /tmp/zapret2.d/autotune.pid ]"
cp /tmp/hosts.saved /etc/hosts
cp /tmp/google.saved $GL 2>/dev/null || : > $GL
$AT status | sed 's/^/    /'
grep -E 'measuring|rejected' /tmp/zapret2.d/autotune.log | sed 's/^/    /'
sed 's/^/    /' /tmp/zapret2.d/autotune.res
check "run finished"              "$AT status | grep -q 'state: finished'"
check "queue rules only for the router's own connections (LAN traffic never queued)" "grep -q 'chain local' /tmp/zapret2.d/autotune/nft.dump && grep -q 'queue' /tmp/zapret2.d/autotune/nft.dump && ! grep 'queue' /tmp/zapret2.d/autotune/nft.dump | grep -vq 'ct mark & 0x08000000 != 0x00000000'"
check "baseline measured alone, first" "grep -m 1 'measuring' /tmp/zapret2.d/autotune.log | grep -q 'measuring baseline (no bypass): 1 of'"
bn=$(awk -F'|' '$5 == "baseline" { print $1; exit }' /tmp/zapret2.d/autotune/queue); cn=$(awk -F'|' '$5 == "current" { print $1; exit }' /tmp/zapret2.d/autotune/queue)
check "the baseline ran with no strategy in any profile (the google profile too); the current strategy kept them" "[ -n '$bn' ] && grep -q -- '--lua-desync=pass' /tmp/zapret2.d/autotune/cmd.$bn && ! grep -q 'multidisorder' /tmp/zapret2.d/autotune/cmd.$bn && grep -q 'multidisorder' /tmp/zapret2.d/autotune/cmd.$cn"
check "candidates measured in one parallel batch" "grep -q 'measuring candidates: 2 3 4 5 6 7 of' /tmp/zapret2.d/autotune.log"
check "the best re-checked alone with 3 attempts" "[ \$(grep -c 'measuring re-check alone: [0-9]* of' /tmp/zapret2.d/autotune.log) -ge 3 ] && [ \$(grep -c '^#confirmed|tls|' /tmp/zapret2.d/autotune.res) -ge 3 ]"
check "multisplit:pos=2 opened every time" "grep -q '^tls|\\([1-9][0-9]*\\)|\\1|[0-9]*|blockcheck|--payload=tls_client_hello --lua-desync=multisplit:pos=2$' /tmp/zapret2.d/autotune.res"
check "drop opened 0/4 (no mixing with the others)" "grep -q '^tls|0|4|0|blockcheck|--lua-desync=drop$' /tmp/zapret2.d/autotune.res"
check "built-in multidisorder opened every time" "grep -q '^tls|\\([1-9][0-9]*\\)|\\1|[0-9]*|builtin|--payload=tls_client_hello --lua-desync=multidisorder:pos=1,midsld$' /tmp/zapret2.d/autotune.res"
check "best result first: a re-checked one, 6/6" "head -n 1 /tmp/zapret2.d/autotune.res | grep -q '^tls|6|6|' && grep -qF \"#confirmed|tls|\$(head -n 1 /tmp/zapret2.d/autotune.res | cut -d'|' -f6-)\" /tmp/zapret2.d/autotune.res"
check "invalid candidate rejected" "grep -q 'rejected by nfqws2' /tmp/zapret2.d/autotune.log && ! grep -q nosuchfunc /tmp/zapret2.d/autotune.res"
check "TCP 16-20 checked for the finalists (pass + freeze told apart)" "grep -q 'TCP 16-20 check on: .*at1.test' /tmp/zapret2.d/autotune.log && grep -q 'TCP 16-20 check on: .*stall.test' /tmp/zapret2.d/autotune.log && [ \$(grep -c '^#1620|tls|1|2|' /tmp/zapret2.d/autotune.res) -ge 3 ] && grep -q 'TCP 16-20: 1/2' /tmp/zapret2.d/autotune.log"
check "first pass reports its coverage" "grep -q 'NOTE: all [0-9]* candidates tried' /tmp/zapret2.d/autotune.log"
check "duplicates measured once"  "[ \$(grep -c '^tls|.*lua-desync=fakedsplit:pos=midsld:tcp_md5' /tmp/zapret2.d/autotune.res) = 1 ]"
ls -la /tmp/zapret2.d/autotune/ | grep nfq | sed 's/^/    /'
grep -m 3 -E 'sport=' /tmp/zapret2.d/autotune/nfq.1.log | sed 's/^/    nfq.1: /'
dn=$(awk -F'|' '$6 ~ /lua-desync=drop$/ { print $1 }' /tmp/zapret2.d/autotune/queue)
echo "    drop candidate = $dn; cmdline: $(cut -c1-300 /tmp/zapret2.d/autotune/cmd.$dn)"
grep -E 'matches|LUA: drop|payload_type=tls|hostname' /tmp/zapret2.d/autotune/nfq.$dn.log | head -n 12 | sed 's/^/    drop: /'
mn=$(awk -F'|' '$5 == "builtin" && $6 == "--payload=tls_client_hello --lua-desync=multidisorder:pos=1,midsld" { print $1 }' /tmp/zapret2.d/autotune/queue)
echo "    multidisorder candidate = $mn, probes: $(tr '\n' ';' < /tmp/zapret2.d/autotune/probe.$mn)"
grep -E 'flags=|rawsend|error|fail' /tmp/zapret2.d/autotune/nfq.$mn.log | head -n 10 | sed 's/^/    md: /'
sed 's/^/    nft: /' /tmp/zapret2.d/autotune/nft.dump 2>/dev/null | head -n 40
attr_ok=1; seen=0
for f in /tmp/zapret2.d/autotune/nfq.*.log; do
	[ -f "$f" ] || continue
	n=${f##*/nfq.}; n=${n%.log}
	a=$(( 42000 + n * 100 )); b=$(( a + 99 ))
	bad=$( grep -oE 'sport=[0-9]+ dport=443|sport=443 dport=[0-9]+' "$f" | grep -oE '[0-9]+' | grep -vx 443 |
		awk -v A=$a -v B=$b '$1 < A || $1 > B' | head -n 1 )
	[ -n "$bad" ] && { attr_ok=0; echo "    candidate $n saw foreign port $bad"; }
	grep -q 'sport=' "$f" && seen=$((seen+1))
done
check "every test nfqws2 saw traffic"     "[ $seen -ge 4 ]"
check "no test nfqws2 saw a foreign port" "[ $attr_ok = 1 ]"
check "live config never changed" "[ \"\$(cfgsum)\" = \"$SUMA\" ]"
check "nft test table removed"    "! nft list table inet zapret2_autotune"
check "no test nfqws2 left"       "! pgrep -f 'qnum=410'"
check "watchdog gone after the run" "[ ! -f /tmp/zapret2.d/autotune.wd.pid ]"

AUTOTUNE_BC_LIST=/tmp/at-bclist.txt AUTOTUNE_PROBE=/tmp/at-probe-slow.sh AUTOTUNE_RESTART=true $AT start tls rutracker.org - - quick 1 60 2 blockcheck >/dev/null 2>&1
sleep 2
check "second run is running"     "$AT status | grep -q 'state: running'"
$LUCI/safe-apply.sh apply 0 restart > /tmp/at-sa.log 2>&1; rc=$?
check "safe-apply refused meanwhile" "[ $rc = 13 ]"
$LUCI/blockcheck.sh start x.org quick tls13 4 1 1 5 1 >/dev/null 2>&1; rc=$?
check "blockcheck refused meanwhile" "[ $rc = 2 ]"
AUTOTUNE_RESTART=true $AT abort > /tmp/at-a.log 2>&1
check "abort reported"            "grep -q 'autotune aborted' /tmp/at-a.log"
check "state aborted"             "$AT status | grep -q 'state: aborted'"
check "probes gone after abort"   "! pgrep -f at-probe-slow.sh"
check "config intact after abort" "[ \"\$(cfgsum)\" = \"$SUMA\" ]"
AUTOTUNE_BC_LIST=/tmp/at-bclist.txt AUTOTUNE_PROBE=/tmp/at-probe-slow.sh AUTOTUNE_RESTART=true $AT start tls rutracker.org - - quick 1 0 2 blockcheck >/dev/null 2>&1; rc=$?
check "no time limit accepted (0)" "[ $rc = 0 ] && grep -q 'limit=none' /tmp/zapret2.d/autotune.log"
sleep 2
AUTOTUNE_RESTART=true $AT abort > /tmp/at-a3.log 2>&1
check "aborted run kept for its page" "[ -f /tmp/zapret2.d/at.autotune.log ] && $AT status autotune | grep -q 'state: aborted'"
AUTOTUNE_LIMIT_S=3 AUTOTUNE_BC_LIST=/tmp/at-bclist.txt AUTOTUNE_PROBE=/tmp/at-probe-slow.sh AUTOTUNE_RESTART=true $AT start tls rutracker.org - - quick 1 60 2 blockcheck >/dev/null 2>&1
sleep 9
check "time limit aborts the run" "$AT status | grep -q 'state: aborted' && grep -q 'time limit reached' /tmp/zapret2.d/autotune.log"
check "no probes after the limit" "! pgrep -f at-probe-slow.sh"
printf 'ws0 @sys net.ipv4.tcp_window_scaling=0\nts0 @sys net.ipv4.tcp_timestamps=0\nts0-sack0 @sys net.ipv4.tcp_timestamps=0,net.ipv4.tcp_sack=0\nmss1300 @mss 1300\n' > /tmp/lab.list
cat > /tmp/labprobe.sh <<'LP'
#!/bin/sh
p=$3
if [ "$(sysctl -n net.ipv4.tcp_timestamps)" = 0 ] && [ "$(sysctl -n net.ipv4.tcp_sack)" = 1 ]; then echo "ok 90"; exit 0; fi
[ "$p" = 42014 ] && { echo nosyn; exit 0; }
case $(( p % 2 )) in 0) echo "ok 480" ;; *) echo "cut" ;; esac
LP
chmod 755 /tmp/labprobe.sh
rm -f /tmp/zapret2.d/lab.res /tmp/lab.log
AUTOTUNE_LAB_LOG=/tmp/lab.log AUTOTUNE_LAB_TARGETS='rr1---sn-test1.googlevideo.com=74.125.104.201,rr2---sn-test1.googlevideo.com=74.125.104.202' AUTOTUNE_LAB_LIST=/tmp/lab.list AUTOTUNE_LAB_PROBE=/tmp/labprobe.sh AUTOTUNE_LAB_GAP=0 AUTOTUNE_LAB_PACE=0 $AT lab run > /tmp/lab.log 2>&1
grep -E '^\s+\[|failed before|^Result|^  [a-z]' /tmp/lab.log | sed 's/^/    /' | cut -c1-170
check "range lab: the strategy in use is tried on 10 pairs (source port, server), every method then on the pairs that failed plus one that worked, and the strategy in use once more" "grep -q '\[in use\] answered 5 of 10' /tmp/lab.log && grep -q '\[ts0\] answered 5 of 5' /tmp/lab.log && grep -q '\[ws0\] answered 1 of 5' /tmp/lab.log && grep -q '\[mss1300\] answered 1 of 5' /tmp/lab.log && grep -q '\[in use, again\] answered 1 of 5' /tmp/lab.log"
check "range lab: the result names what each method did to the pairs that failed (4 of 4 for the one that helps, 0 of 4 for the rest and for the repeat)" "grep -qx '#labbad|ts0|4|4' /tmp/zapret2.d/lab.res && grep -qx '#labbad|ws0|0|4' /tmp/zapret2.d/lab.res && grep -qx '#labbad|ts0-sack0|0|4' /tmp/zapret2.d/lab.res && grep -qx '#labbad|in use, again|0|4' /tmp/zapret2.d/lab.res && grep -qx '#labend|done' /tmp/zapret2.d/lab.res"
check "range lab: every pair that failed is tried again from up to 3 other source ports; the result counts on which port it answered" "grep -qx '#labredial|5|4|0|1|0' /tmp/zapret2.d/lab.res && grep -q 'another port\] 5 pairs that failed.*from the 1st 4, the 2nd 0, the 3rd 1, from none 0' /tmp/lab.log && grep -q '42003:3rd' /tmp/lab.log"
AUTOTUNE_LAB_LOG=/tmp/lab2.log AUTOTUNE_LAB_TARGETS='rr1---sn-test1.googlevideo.com=74.125.104.201,rr2---sn-test1.googlevideo.com=74.125.104.202' AUTOTUNE_LAB_PROBE=/tmp/labprobe.sh AUTOTUNE_LAB_GAP=0 AUTOTUNE_LAB_PACE=0 $AT lab run > /tmp/lab2.log 2>&1
check "range lab: the shipped list of methods is empty = the other ports and the repeat only, no method round" "grep -q '#labredial|5|4|0|1|0' /tmp/zapret2.d/lab.res && grep -qx '#labend|done' /tmp/zapret2.d/lab.res && grep -qx '#labbad|in use, again|0|4' /tmp/zapret2.d/lab.res && ! grep -q '\[ts0\]' /tmp/lab2.log"
AUTOTUNE_LAB_LIST=/tmp/lab.list AUTOTUNE_LAB_LOG=/tmp/lab.log AUTOTUNE_LAB_TARGETS='rr1---sn-test1.googlevideo.com=74.125.104.201,rr2---sn-test1.googlevideo.com=74.125.104.202' AUTOTUNE_LAB_PROBE=/tmp/labprobe.sh AUTOTUNE_LAB_GAP=0 AUTOTUNE_LAB_PACE=0 $AT lab run > /tmp/lab.log 2>&1
check "range lab: every method was a strategy nfqws2 accepts (the fake in front of the strategy in use), the test table and nfqws2 are gone afterwards" "! grep -q 'not accepted by nfqws2' /tmp/lab.log && ! nft list table inet zapret2_autotune >/dev/null 2>&1 && [ -z \"\$(ls /tmp/zapret2.d/lab/nfq.*.pid 2>/dev/null)\" ]"
printf '#!/bin/sh\necho "ok 100"\n' > /tmp/labprobe.sh
AUTOTUNE_LAB_LOG=/tmp/lab.log AUTOTUNE_LAB_TARGETS='rr1---sn-test1.googlevideo.com=74.125.104.201' AUTOTUNE_LAB_LIST=/tmp/lab.list AUTOTUNE_LAB_PROBE=/tmp/labprobe.sh AUTOTUNE_LAB_GAP=0 AUTOTUNE_LAB_PACE=0 $AT lab run > /tmp/lab.log 2>&1
check "range lab: a method that changes the SYN of the router's own test connections (TCP options by sysctl, MSS by a rule of the test table) leaves the settings as they were" "[ \"\$(sysctl -n net.ipv4.tcp_timestamps)\" = 1 ] && [ \"\$(sysctl -n net.ipv4.tcp_window_scaling)\" = 1 ] && [ \"\$(sysctl -n net.ipv4.tcp_sack)\" = 1 ] && [ ! -f /tmp/zapret2.d/lab.sys ] && ! grep -q 'MSS rule was not accepted' /tmp/lab.log"
check "range lab: every pair answers with the strategy in use = it stops there (10 connections, no method tried)" "grep -q 'nothing to improve' /tmp/lab.log && grep -qx '#labend|nobad' /tmp/zapret2.d/lab.res && ! grep -q '\[ts0\]' /tmp/lab.log"
rm -f /tmp/zapret2.d/yt-nodes.labk; [ -f /tmp/zapret2.d/yt-nodes ] && mv /tmp/zapret2.d/yt-nodes /tmp/zapret2.d/yt-nodes.labk
AUTOTUNE_LAB_LOG=/tmp/lab.log AUTOTUNE_LAB_PROBE=/tmp/labprobe.sh $AT lab run > /tmp/lab.log 2>&1
check "range lab: no filtered server known = it says to run the YouTube check, probes nothing" "grep -q 'run the YouTube check' /tmp/lab.log && ! grep -q 'answered' /tmp/lab.log"
[ -f /tmp/zapret2.d/yt-nodes.labk ] && mv /tmp/zapret2.d/yt-nodes.labk /tmp/zapret2.d/yt-nodes
check "range lab: status reports idle and the last result lines" "$AT lab status | grep -qx 'state|idle'"
rm -rf /tmp/zapret2.d/lab /tmp/zapret2.d/lab.* /tmp/lab.log /tmp/lab2.log /tmp/lab.list /tmp/labprobe.sh
}

sec_20()
{
echo
echo "================ [t+$(( $(date +%s) - T0 ))s] 20. strategy catalog: every entry starts on stock zapret2 ================"
fx_env
check "catalog installed"         "[ -s $CAT ]"
cat_bad=0; cat_n=0
grep -vE '^[[:blank:]]*(#|$)' $CAT > /tmp/cat.lines
cat_n=$(grep -c . /tmp/cat.lines)
cat_bad=$(grep -vcE '^(tls|quic|voice|vtls)\|' /tmp/cat.lines)
awk -F'|' '$1 == "tls" || $1 == "quic" || $1 == "voice" || $1 == "vtls" { printf "%s%s %s\n", (n++ ? "--new " : ""),
	($1 == "quic" ? "--filter-udp=443 --filter-l7=quic" : ($1 == "voice" ? "--filter-udp=19294-19344,50000-50100 --filter-l7=discord,stun" : ($1 == "vtls" ? "--filter-tcp=2053,2083,2087,2096,8443 --hostlist-domains=discord.media" : "--filter-tcp=443 --filter-l7=tls"))), $3 }' /tmp/cat.lines > /tmp/cat.all
if ! $LUCI/check-opt.sh -t /tmp/cat.all > /tmp/cat.all.log 2>&1; then
	while IFS='|' read -r kind tech act; do
		case "$kind" in
			tls)  echo "--filter-tcp=443 --filter-l7=tls $act" > /tmp/cat1.txt ;;
			quic) echo "--filter-udp=443 --filter-l7=quic $act" > /tmp/cat1.txt ;;
			voice) echo "--filter-udp=19294-19344,50000-50100 --filter-l7=discord,stun $act" > /tmp/cat1.txt ;;
			vtls) echo "--filter-tcp=2053,2083,2087,2096,8443 --hostlist-domains=discord.media $act" > /tmp/cat1.txt ;;
			*)    continue ;;
		esac
		if ! $LUCI/check-opt.sh -t /tmp/cat1.txt > /tmp/cat1.log 2>&1; then
			cat_bad=$((cat_bad + 1))
			echo "    REJECTED: $kind|$tech|$act"
			grep -E 'not exist|FAIL|error' /tmp/cat1.log | head -n 2 | sed 's/^/      /'
		fi
	done < /tmp/cat.lines
	[ $cat_bad = 0 ] && cat_bad=1
fi
echo "    $cat_n entries checked"
check "catalog has tls, quic and Discord voice and voice gateway entries" "grep -q '^tls|' $CAT && grep -q '^quic|' $CAT && grep -q '^voice|' $CAT && grep -q '^vtls|' $CAT"
sh -c ". $LUCI/comfunc.sh; sed -n '/^builtin_candidates()/,/^}/p' $LUCI/autotune.sh > /tmp/bc.sh; . /tmp/bc.sh; builtin_candidates vtls" | awk '{ printf "%s--filter-tcp=2053,2083,2087,2096,8443 --hostlist-domains=discord.media %s\n", (n++ ? "--new " : ""), $0 }' | sh -c ". $LUCI/comfunc.sh; decl_fix" > /tmp/vt-bi.opt
check "the voice gateway selection (builtin, with the stock Google ClientHello blob) starts on stock zapret2" "[ \$(grep -c 'filter-tcp=2053' /tmp/vt-bi.opt) -ge 12 ] && grep -q 'blob=tls_clienthello_www_google_com:@' /tmp/vt-bi.opt && $LUCI/check-opt.sh -t /tmp/vt-bi.opt"
check "every catalog entry accepted by nfqws2 (Lua init)" "[ $cat_n -gt 40 ] && [ $cat_bad = 0 ]"
check "no phase-zero or speed-killing techniques" "! grep -vE '^[[:blank:]]*#' $CAT | grep -qE 'syndata|oob|wssize|synack'"
check "only built-in or inline blobs (or the one tls_client_hello_clone makes)" "! grep -vE '^[[:blank:]]*#' $CAT | grep -oE 'blob=[A-Za-z0-9_]+' | grep -vqE 'blob=(fake_default_tls|fake_default_quic|chclone|0x[0-9a-f]+)$'"
}

sec_21()
{
echo
echo "================ [t+$(( $(date +%s) - T0 ))s] 21. autotune from the catalog (no blockcheck2) ================"
fx_env; fx_at
cp /etc/hosts /tmp/hosts.saved
echo "$STUB_IP at1.test at2.test open.test blk.test stall.test" >> /etc/hosts
cp $GL /tmp/google.saved 2>/dev/null
printf '%s\n' youtube.com googlevideo.com > $GL
SUMA=$(cfgsum)
printf '%s\n' '#!/bin/sh' 'echo BLOCKCHECK2-WAS-CALLED' 'exit 1' > /tmp/at-nobc.sh; chmod 755 /tmp/at-nobc.sh
BLOCKCHECK2=/tmp/at-nobc.sh AUTOTUNE_CURL_OPT=-k $AT start tls at1.test,at2.test - - force 1 60 1 catalog-plugin - fast > /tmp/at-c.log 2>&1; rc=$?
check "catalog run started"       "[ $rc = 0 ]"
i=0; while ! $AT status | grep -q 'state: finished' && [ $i -lt 240 ]; do sleep 2; i=$((i+1)); done
$AT status | sed 's/^/    /'
check "catalog run finished"      "$AT status | grep -q 'state: finished'"
check "blockcheck2 not used, zapret2 not stopped" "! grep -q 'BLOCKCHECK2-WAS-CALLED\|stopping zapret2' /tmp/zapret2.d/autotune.log"
ntls=$(grep -c '^tls|' $CAT)
nres=$(grep -c '^tls|.*|catalog|' /tmp/zapret2.d/autotune.res)
echo "    catalog tls entries: $ntls, measured from the catalog: $nres"
check "force = every tls catalog entry measured (minus the one equal to the current strategy)" "[ $nres -ge $(( ntls - 1 )) ]"
for t in 'ipfrag:ipfrag_pos_tcp' 'lua-desync=rst:' 'tls_client_hello_clone' 'send:delay' 'multidisorder_legacy'; do
	grep '^tls|' /tmp/zapret2.d/autotune.res | grep -F -- "$t" | sed 's/^/    /' | cut -c1-150
done
check "code-derived techniques work end to end (ipfrag, rst, clone, delay, legacy)" "for t in 'ipfrag:ipfrag_pos_tcp' 'lua-desync=rst:' 'tls_client_hello_clone' 'send:delay' 'multidisorder_legacy'; do n=\$(grep '^tls|' /tmp/zapret2.d/autotune.res | grep -cF -- \"\$t\"); [ \$n -ge 2 ] || exit 1; grep '^tls|' /tmp/zapret2.d/autotune.res | grep -F -- \"\$t\" | grep -q '^tls|0|' && exit 1; done; exit 0"
check "no catalog entry rejected"  "! grep -q 'rejected by nfqws2' /tmp/zapret2.d/autotune.log"
check "baseline measured"          "grep -q '^tls|[0-9]*|[0-9]*|[0-9]*|baseline|' /tmp/zapret2.d/autotune.res"
check "all-open domains reported"  "grep -q '^#allopen|tls|at1.test at2.test' /tmp/zapret2.d/autotune.res"
check "live config never changed"  "[ \"\$(cfgsum)\" = \"$SUMA\" ]"
pc1=$(cat /tmp/zapret2.d/autotune.ports.scan 2>/dev/null)
AUTOTUNE_CURL_OPT=-k $AT start tls at1.test - - quick 1 60 1 catalog-plugin - fast >/dev/null 2>&1
i=0; while ! $AT status | grep -q 'state: finished' && [ $i -lt 120 ]; do sleep 2; i=$((i+1)); done
pc2=$(cat /tmp/zapret2.d/autotune.ports.scan 2>/dev/null)
echo "    scan ports used so far: after the first run ${pc1:-?}, after the second ${pc2:-?}"
check "fast scan: a run takes the ports after those of the run before" "[ ${pc1:-0} -ge 150 ] && [ ${pc2:-0} -gt ${pc1:-0} ]"
nq=$(grep -c '^tls|.*|catalog|' /tmp/zapret2.d/autotune.res)
nt=$(grep -vE '^[[:blank:]]*#' $CAT | awk -F'|' '$1 == "tls" { print $2 }' | sort -u | wc -l)
echo "    quick: $nq catalog candidates, $nt techniques"
check "quick = one entry per technique" "[ $nq -le $nt ] && [ $nq -ge $(( nt - 1 )) ]"

cat > /tmp/at-probe2.sh <<'EOS'
#!/bin/sh
n=$(( (${3%%-*} - 42000) / 100 ))
src=$(awk -F'|' -v N=$n '$1 == N { print $5 }' /tmp/zapret2.d/autotune/queue)
case "$1" in
	open.test) echo "ok 50" ;;
	blk.test)  [ "$src" = baseline ] && echo fail || echo "ok 80" ;;
	*)         echo fail ;;
esac
EOS
chmod 755 /tmp/at-probe2.sh
AUTOTUNE_PROBE=/tmp/at-probe2.sh $AT start tls open.test,blk.test - - quick 2 60 1 catalog-plugin - fast >/dev/null 2>&1
i=0; while ! $AT status | grep -q 'state: finished' && [ $i -lt 120 ]; do sleep 2; i=$((i+1)); done
grep -E 'baseline|current|#open' /tmp/zapret2.d/autotune.res | sed 's/^/    /'
check "open-without-bypass domain reported"  "grep -q '^#open|tls|open.test$' /tmp/zapret2.d/autotune.res"
check "baseline counted on blocked domains only (0/2)" "grep -q '^tls|0|2|0|baseline|' /tmp/zapret2.d/autotune.res"
check "strategies counted on blocked domains only (re-check: 3/3)" "grep -q '^tls|3|3|80|current|' /tmp/zapret2.d/autotune.res"
LT=$LUCI/lite.sh; rm -rf /tmp/lited2; mkdir -p /tmp/lited2
[ -f /etc/zapret2-luci/ui-prefs.json ] && cp /etc/zapret2-luci/ui-prefs.json /tmp/lt.prefs.keep
printf '%s' '{"selection":{"domains_tls":"open.test\nblk.test","domains_google":"blk.test","domains_quic":"blk.test"}}' > /etc/zapret2-luci/ui-prefs.json
printf '%s\n' '#!/bin/sh' 'exit 0' > /tmp/lt-probe-ok.sh; chmod 755 /tmp/lt-probe-ok.sh
printf '%s\n' '#!/bin/sh' 'echo "$*" >> /tmp/lt-diag.calls' > /tmp/lt-diag.sh; chmod 755 /tmp/lt-diag.sh; rm -f /tmp/lt-diag.calls
printf '%s\n' '#!/bin/sh' 'echo "OK    z2k: 5 strategies, 5 pass the checks, 0 rejected, 0 blobs"' 'echo "FAIL  flowseal: none of the expected files"' 'exit 1' > /tmp/lt-cat.sh; chmod 755 /tmp/lt-cat.sh
t0=$(date +%s)
LITE_TG=/tmp/lt-diag.sh LITE_CATALOG=/tmp/lt-cat.sh AUTOTUNE_PROBE=/tmp/at-probe2.sh LITE_DIAG=/tmp/lt-diag.sh LITE_DIR=/tmp/lited2 LITE_ST=/tmp/lite2.st LITE_LOG=/tmp/lite2.log LITE_VOICE=0 LITE_FG=1 LITE_NOWAIT=1 LITE_POLL=2 LITE_PROBE=/tmp/lt-probe-ok.sh $LT start > /tmp/lt-run.log 2>&1; rcl=$?
echo "    the whole Lite run: rc=$rcl, $(( $(date +%s) - t0 )) s, stage: $(cat /tmp/lite2.st 2>/dev/null)"
grep '^###' /tmp/lite2.log | cut -c1-150 | sed 's/^/    /'
LB=$(awk -F'|' '$1 == "tls" && $2 + 0 > 0 && $5 != "baseline" { print substr($0, length($1) + length($2) + length($3) + length($4) + length($5) + 6); exit }' /tmp/lited2/lite.res 2>/dev/null | tr -s ' ')
LC=$($AT actions | sed -n 's/^tls|//p' | tr -s ' ')
LSL=$(LITE_DIAG=/tmp/lt-diag.sh LITE_DIR=/tmp/lited2 LITE_ST=/tmp/lite2.st LITE_VOICE=0 $LT status | grep '^lite|')
LST=$(LITE_DIR=/tmp/lited2 LITE_ST=/tmp/lite2.st LITE_VOICE=0 $LT status)
check "Lite mode: the setup switches it on" "[ '$LSL' = 'lite|on' ]"
check "Lite mode, one click from start to end: zapret2's autostart is seen to, the router checked, the strategies measured on the domains of the Selection tab for all three profiles, the best one of the general profile is in the config, the YouTube switches are set to automatic, the sites are checked after it" "[ $rcl = 0 ] && grep -q '^done|' /tmp/lite2.st && [ -n '$LB' ] && [ '$LB' = '$LC' ] && echo \"\$LST\" | grep -q '^profile|tls|1|[1-9]' && echo \"\$LST\" | grep -q '^profile|google|1|[1-9]' && echo \"\$LST\" | grep -q '^profile|quic|1|[1-9]' && echo \"\$LST\" | grep -qE '^verify\|[0-9]+\|2\|2\|\$' && grep -qE 'applied:|kept' /tmp/lite2.log && grep -qx health /tmp/lt-diag.calls && grep -qx 'skipcache mode others auto' /tmp/lt-diag.calls && grep -qx 'skipcache hide auto' /tmp/lt-diag.calls && grep -qx 'fastfail self on' /tmp/lt-diag.calls"
check "Lite mode: no catalog auto-update by default, Telegram and YouTube automatic" "! grep -q 'updating the strategy catalogs' /tmp/lite2.log && grep -qx on /tmp/lt-diag.calls && grep -qx 'ytauto on' /tmp/lt-diag.calls"
if [ -f /tmp/lt.prefs.keep ]; then mv -f /tmp/lt.prefs.keep /etc/zapret2-luci/ui-prefs.json; else rm -f /etc/zapret2-luci/ui-prefs.json; fi
rm -rf /tmp/lited2 /tmp/lite2.st /tmp/lite2.log /tmp/lt-cat.sh /tmp/lt-probe-ok.sh /tmp/lt-run.log /tmp/lt-diag.sh /tmp/lt-diag.calls
uci set zapret2.config.NFQWS2_OPT="$ATOPT"; uci commit zapret2; $LUCI/safe-apply.sh apply 0 sync >/dev/null 2>&1
DF=/tmp/at-dnsfx; rm -rf $DF; mkdir -p $DF/127.0.0.1 $DF/8.8.8.8 $DF/cloudflare $DF/google $DF/dot
echo 1.2.3.4 > $DF/cloudflare/example.com; : > $DF/dot/dns.google
echo 10.0.0.1 > $DF/127.0.0.1/blk.test; echo 104.16.1.1 > $DF/cloudflare/blk.test; echo 10.0.0.1 > $DF/8.8.8.8/blk.test
echo 93.1.1.1 > $DF/127.0.0.1/blk2.test; echo 93.1.2.2 > $DF/cloudflare/blk2.test; echo 93.1.1.1 > $DF/8.8.8.8/blk2.test
for d in c d; do echo 95.213.1.1 > $DF/127.0.0.1/$d.test; done; echo 31.1.1.1 > $DF/cloudflare/c.test; echo 41.1.1.1 > $DF/cloudflare/d.test
echo 198.18.0.5 > $DF/127.0.0.1/f.test; echo 61.1.1.1 > $DF/cloudflare/f.test; echo 51.1.1.1 > $DF/cloudflare/e.test
echo 71.7.7.7 > $DF/127.0.0.1/g.test; echo 81.8.8.8 > $DF/cloudflare/g.test; echo 81.8.8.9 > $DF/8.8.8.8/g.test
DIAG_DNS_TEST=$DF $LUCI/diag.sh dnsv blk.test,blk2.test,c.test,d.test,e.test,f.test,g.test > /tmp/dnsv.out 2>&1
grep -v '^#dnsdo' /tmp/dnsv.out | sed 's/^/    /'
check "dnsv: private address = spoof, same /16 = ok, one address for two domains = stub, no answer = nodns, 198.18/15 = proxy, else differs" "grep -qx 'blk.test|spoof|10.0.0.1|104.16.1.1|10.0.0.1' /tmp/dnsv.out && grep -q '^blk2.test|ok|' /tmp/dnsv.out && grep -q '^c.test|stub|' /tmp/dnsv.out && grep -q '^d.test|stub|' /tmp/dnsv.out && grep -q '^e.test|nodns||51.1.1.1|' /tmp/dnsv.out && grep -q '^f.test|fakeip|' /tmp/dnsv.out && grep -q '^g.test|differs|' /tmp/dnsv.out"
echo 77.1.1.1 > $DF/127.0.0.1/h.test; echo 88.1.1.1 > $DF/cloudflare/h.test; echo 55.5.5.5 > $DF/8.8.8.8/h.test
echo 55.6.6.6 > $DF/127.0.0.1/i.test; echo 66.1.1.1 > $DF/cloudflare/i.test; echo 55.6.6.6 > $DF/8.8.8.8/i.test
for d in j k; do echo 64.233.164.91 > $DF/127.0.0.1/$d.test; done; echo 142.251.1.1 > $DF/cloudflare/j.test; echo 142.251.2.2 > $DF/cloudflare/k.test
DIAG_DNS_TEST=$DF $LUCI/diag.sh dnsv h.test,i.test,j.test,k.test 2>&1 | grep -v '^#' > /tmp/dnsv2.out
sed 's/^/    /' /tmp/dnsv2.out
check "dnsv: a router with its own encrypted DNS is not blamed for what port 53 to 8.8.8.8 gets - another address than both = differs; the replaced answer itself handed out = spoof" "grep -q '^h.test|differs|' /tmp/dnsv2.out && grep -q '^i.test|spoof|' /tmp/dnsv2.out"
check "dnsv: one address for two names of the same service (their honest addresses are neighbours) is not a block page" "grep -q '^j.test|differs|' /tmp/dnsv2.out && grep -q '^k.test|differs|' /tmp/dnsv2.out"
DIAG_DNS_TEST=$DF DIAG_DNS_DOMAINS=h.test DIAG_HEALTH_SITES=at1.test $LUCI/diag.sh health 2>&1 | grep '^@.*|dns-' > /tmp/dnsh.out
DIAG_DNS_TEST=$DF DIAG_DNS_DOMAINS=i.test DIAG_HEALTH_SITES=at1.test $LUCI/diag.sh health 2>&1 | grep '^@.*|dns-' > /tmp/dnsi.out
cat /tmp/dnsh.out /tmp/dnsi.out | cut -c1-100 | sed 's/^/    /'
check "health: port 53 replaced while the router answers something else = only the provider is named (dns-isp); the router handing the replaced answer out = dns-router" "grep -q '^@ok|dns-isp|' /tmp/dnsh.out && grep -q '^@warn|dns-router|' /tmp/dnsi.out"
check "DNS spoofing on stock OpenWrt offers the packaged automatic encrypted-DNS setup; GL.iNet keeps its own DNS controls" "grep -q '^@warn|dns-router|dns-encrypted|' /tmp/dnsi.out && grep -q 'dns_fix=dns-encrypted' $LUCI/diag.sh && grep -q 'encrypted-dns.sh' $LUCI/diag.sh && grep -q 'setup auto' $LUCI/diag.sh && grep -qF ': > /etc/config/stubby' $LUCI/encrypted-dns.sh && grep -qF ': > /etc/config/https-dns-proxy' $LUCI/encrypted-dns.sh && grep -q \"'dns-encrypted': () => _('Choose and configure a working encrypted DNS server')\" /www/luci-static/resources/view/zapret2/diagnost.js"
check "dnsv: which encrypted resolvers answer from here, port 53 replaced" "grep -qx '#dnsdoh|cloudflare|ok' /tmp/dnsv.out && grep -qx '#dnsdoh|nextdns|fail' /tmp/dnsv.out && grep -qx '#dnsdot|dns.google|ok' /tmp/dnsv.out && grep -qx '#dnsdot|dns.quad9.net|fail' /tmp/dnsv.out && grep -qx '#dnsplain|tampered|blk.test' /tmp/dnsv.out"
DIAG_DNS_TEST=$DF $LUCI/diag.sh dns blk.test,blk2.test > /tmp/dnst.out 2>&1
check "diag dns (the page): in words, what answers here, what to do" "grep -q 'SPOOF' /tmp/dnst.out && grep -q 'DoH cloudflare *answers' /tmp/dnst.out && grep -q 'DoT dns.google:853 *handshake ok' /tmp/dnst.out && grep -q 'https-dns-proxy' /tmp/dnst.out"
printf '#!/bin/sh\necho fail\n' > /tmp/at-probe0.sh; chmod 755 /tmp/at-probe0.sh
AUTOTUNE_DNS=1 AUTOTUNE_DNS_FIX=0 DIAG_DNS_TEST=$DF AUTOTUNE_PROBE=/tmp/at-probe0.sh $AT start tls blk.test,blk2.test - - quick 1 60 1 catalog-plugin - fast >/dev/null 2>&1
i=0; while ! $AT status | grep -q 'state: finished' && [ $i -lt 120 ]; do sleep 2; i=$((i+1)); done
grep -E 'DNS|no strategy opened' /tmp/zapret2.d/autotune.log | sed 's/^/    /' | cut -c1-160
check "DNS warnings before selection identify suspicious router answers separately" "grep -q '^WARNING: Router DNS suspicious or missing: .*blk.test' /tmp/zapret2.d/autotune.log"
check "selection: the DNS of every domain checked first, the wrong one in the results (#dns) and the log" "grep -q 'DNS check' /tmp/zapret2.d/autotune.log && grep -qx '#dns|tls|blk.test|spoof|10.0.0.1|104.16.1.1|10.0.0.1' /tmp/zapret2.d/autotune.res && ! grep -q '^#dns|tls|blk2.test|' /tmp/zapret2.d/autotune.res && grep -qx '#dnsdoh|cloudflare|ok' /tmp/zapret2.d/autotune.res && grep -q 'NOTE: DNS: blk.test - the router gives 10.0.0.1, the encrypted resolvers 104.16.1.1' /tmp/zapret2.d/autotune.log"
check "selection (AUTOTUNE_DNS_FIX=0: at the router's addresses): nothing opened -> the log names DNS as the cause, nothing measured elsewhere" "grep -q 'NOTE: tls: no strategy opened any blocked domain - the router DNS gives wrong addresses for blk.test:' /tmp/zapret2.d/autotune.log && ! grep -q '^#dnsfix' /tmp/zapret2.d/autotune.res"
AUTOTUNE_PROBE=/tmp/at-probe0.sh $AT start tls blk2.test - - quick 1 60 1 catalog-plugin - fast >/dev/null 2>&1
i=0; while ! $AT status | grep -q 'state: finished' && [ $i -lt 120 ]; do sleep 2; i=$((i+1)); done
check "selection without the DNS check (AUTOTUNE_DNS=0): nothing opened -> 'check DNS first'" "grep -q 'NOTE: tls: no strategy opened any blocked domain. DNS was not checked here' /tmp/zapret2.d/autotune.log && ! grep -q '^#dns' /tmp/zapret2.d/autotune.res"
echo "127.0.0.66 dnsfix.test" >> /etc/hosts
echo 10.0.0.9 > $DF/127.0.0.1/dnsfix.test; echo $STUB_IP > $DF/cloudflare/dnsfix.test; echo 10.0.0.9 > $DF/8.8.8.8/dnsfix.test
AUTOTUNE_DNS=1 DIAG_DNS_TEST=$DF AUTOTUNE_CURL_OPT=-k $AT start tls at1.test,dnsfix.test - - quick 1 60 1 catalog-plugin - fast >/dev/null 2>&1
i=0; while ! $AT status | grep -q 'state: finished' && [ $i -lt 120 ]; do sleep 2; i=$((i+1)); done
grep -E 'NOTE: DNS: dnsfix|DNS check:|current:' /tmp/zapret2.d/autotune.log | sed 's/^/    /' | cut -c1-170 | head -n 4
grep -E '^#dnsfix|^#allopen|^#open|^#browser' /tmp/zapret2.d/autotune.res | sed 's/^/    /' | cut -c1-120 | head -n 5
check "a wrongly resolved domain is measured at the address of the encrypted resolvers (opens there), the run says so" "grep -qx '#dnsfix|dnsfix.test|$STUB_IP' /tmp/zapret2.d/autotune.res && grep -q 'NOTE: DNS: dnsfix.test - the router gives 10.0.0.9, .*Measured at $STUB_IP' /tmp/zapret2.d/autotune.log && grep -q '^DNS check: .*1 measured at the addresses of the encrypted resolvers' /tmp/zapret2.d/autotune.log && grep -q '^#allopen|tls|.*dnsfix.test' /tmp/zapret2.d/autotune.res"
check "...the browser-like check connects to that address too" "awk -F'|' '\$1 == \"#browser\" && \$3 + 0 > 0 && \$3 == \$4 { f = 1 } END { exit !f }' /tmp/zapret2.d/autotune.res"
AUTOTUNE_FAILMAX=0 AUTOTUNE_CURL_OPT=-k $AT start tls at1.test,stall.test - - quick 1 60 1 catalog-plugin - fast >/dev/null 2>&1
i=0; while ! $AT status | grep -q 'state: finished' && [ $i -lt 240 ]; do sleep 2; i=$((i+1)); done
grep -m 3 'stalled' /tmp/zapret2.d/autotune.log | sed 's/^/    /' | cut -c1-120
check "frozen transfer counted as stalled, not as opened" "grep -q 'current: 3/6 ok, 3 stalled' /tmp/zapret2.d/autotune.log && ! grep -q '^tls|[1-9][0-9]*|[0-9]*|[0-9]*|current|' /tmp/zapret2.d/autotune.res"
check "the strategies that opened nothing are counted, not listed (#nfail), baseline and current stay" "grep -q '^#nfail|tls|[1-9]' /tmp/zapret2.d/autotune.res && ! grep '^tls|0|' /tmp/zapret2.d/autotune.res | grep -v -e '|baseline|' -e '|current|' | grep -q . && grep -q '^tls|.*|current|' /tmp/zapret2.d/autotune.res"
check "fast: limits from this router's CPU and RAM, probe files of a group in one file" "grep -q 'fast method on this router: up to [0-9]* strategies per test nfqws2, [0-9]* probes at a time, [0-9]* s each ([0-9]* CPU cores, [0-9]* MB RAM available, CPU test [0-9]* ms)' /tmp/zapret2.d/autotune.log && [ -s /tmp/zapret2.d/autotune/probes.all ]"
AUTOTUNE_CURL_OPT=-k $AT start tls at1.test - - quick 1 60 1 catalog-plugin 'at1.test/big,stall.test/big' fast > /tmp/at-cdn.log 2>&1
i=0; while ! $AT status | grep -q 'state: finished' && [ $i -lt 240 ]; do sleep 2; i=$((i+1)); done
grep -E 'CDN speed|current:' /tmp/zapret2.d/autotune.log | sed 's/^/    /' | cut -c1-150 | head -n 4
check "CDN files: threshold from the speed without bypass, a CDN dead without bypass not counted" "grep -q 'CDN speed thresholds.*at1.test/big' /tmp/zapret2.d/autotune.log && ! grep -q 'CDN speed thresholds.*stall.test' /tmp/zapret2.d/autotune.log"
check "CDN downloads count in the result (re-check: 3 sites + 3 CDN)" "grep -q '^tls|[0-9]*|6|[0-9]*|current|' /tmp/zapret2.d/autotune.res && grep -q 'current: .*CDN [0-9]/[0-9]' /tmp/zapret2.d/autotune.log"
check "bad CDN file refused" "$AT start tls at1.test - - quick 1 60 1 catalog-plugin 'https://x.com/a' | grep -q 'bad CDN file'"
check "candidates measured one at a time (parallel 1)" "! grep -q 'measuring candidates: [0-9]* [0-9]' /tmp/zapret2.d/autotune.log"
check "a catalog run belongs to Strategy catalogs, kept apart" "[ \"\$(cat /tmp/zapret2.d/autotune.page)\" = catalog ] && cmp -s /tmp/zapret2.d/autotune.res /tmp/zapret2.d/at.catalog.res && $AT status catalog | grep -q 'files: /tmp/zapret2.d/autotune' && $AT status autotune | grep -q 'files: /tmp/zapret2.d/at.autotune'"
check "the page reads a view made on the router: the best rows, all counted (#more), the log's tail" "[ \$($AT view catalog 1 | grep '^tls|[1-9]' | grep -vc -e '|baseline|' -e '|current|') -le 1 ] && $AT view catalog 1 | grep -q '^#more|tls|[0-9]*|[0-9]*$' && [ \$($AT logtail catalog 5 | wc -l) -eq 5 ] && $AT view nosuch 2>&1 | grep -q 'page must be'"
check "actions: what every profile uses now" "$AT actions | grep -q '^tls|--payload=tls_client_hello --lua-desync=fakedsplit'"
AUTOTUNE_BC_LIST=/tmp/at-bclist.txt AUTOTUNE_RESTART=true AUTOTUNE_CURL_OPT=-k AUTOTUNE_1620_HOSTS='at1.test stall.test' 	$AT start tls at1.test,at2.test - - quick 2 60 1 blockcheck - fast blockcheck > /tmp/at-f.log 2>&1
i=0; while ! $AT status | grep -q 'state: finished' && [ $i -lt 240 ]; do sleep 1; i=$((i+1)); done
grep -E 'fast scan|answered|check alone' /tmp/zapret2.d/autotune.log | sed 's/^/    /' | cut -c1-120
check "fast: one test nfqws2 for the whole group" "grep -q 'fast scan tls: candidates 2-7 of [0-9]* in one nfqws2' /tmp/zapret2.d/autotune.log"
check "fast: the profile follows the mark (drop fails next to working ones), screened on the first domain" "grep -q '^tls|0|1|0|blockcheck|--lua-desync=drop$' /tmp/zapret2.d/autotune.res && grep -q '5 of 6 answered on the first blocked domain' /tmp/zapret2.d/autotune.log && grep -q '^  [1-9][0-9]* of 5 opened all 2 domains' /tmp/zapret2.d/autotune.log && grep -q '^#sites|tls|2|2|' /tmp/zapret2.d/autotune.res"
check "fast: only our probes (group id), the group starts when nfqws2 has bound its queue" "grep -q 'meta skgid 47001' /tmp/zapret2.d/autotune/fast.nft && ! grep -q 'not running with group' /tmp/zapret2.d/autotune.log && ! grep -q 'did not start' /tmp/zapret2.d/autotune.log"
check "fast: invalid candidate narrowed down and dropped" "grep -q 'rejected by nfqws2: .*nosuchfunc' /tmp/zapret2.d/autotune.log && ! grep -q nosuchfunc /tmp/zapret2.d/autotune.res"
check "fast: the best checked alone with 3 full loads until 3 work" "[ \$(grep -c 'measuring check alone, 3 full loads per domain' /tmp/zapret2.d/autotune.log) = 4 ] && [ \$(grep -c '^#confirmed|tls|' /tmp/zapret2.d/autotune.res) = 4 ] && head -n 1 /tmp/zapret2.d/autotune.res | grep -q '^tls|6|6|'"
check "fast: marked in the result, nothing left behind" "grep -q '^#fast|' /tmp/zapret2.d/autotune.res && ! nft list table inet zapret2_autotune && ! pgrep -f 'qnum=41999'"
check "a Blockcheck page run (fast method) is kept apart from Autotune and Strategy catalogs" "[ \"\$(cat /tmp/zapret2.d/autotune.page)\" = blockcheck ] && cmp -s /tmp/zapret2.d/autotune.res /tmp/zapret2.d/at.blockcheck.res && $AT status blockcheck | grep -q 'files: /tmp/zapret2.d/autotune' && $AT status autotune | grep -q 'files: /tmp/zapret2.d/at.autotune' && $AT status catalog | grep -q 'files: /tmp/zapret2.d/at.catalog'"
check "unknown page refused" "$AT start tls at1.test - - quick 1 0 1 blockcheck - fast nosuchpage | grep -q 'page must be'"
AUTOTUNE_BC_LIST=/tmp/at-bclist.txt AUTOTUNE_CURL_OPT=-k $AT start tls at1.test,at2.test - - quick 2 0 1 blockcheck - seq autotune '' tls:2,quic:7 >/dev/null 2>&1
i=0; while ! $AT status | grep -q 'state: finished' && [ $i -lt 240 ]; do sleep 1; i=$((i+1)); done
check "blockcheck source: screened on the first blocked domain, then on all domains at once, no blockcheck2 run" "! grep -q '\[bc-' /tmp/zapret2.d/autotune.log && grep -q 'measuring screening on at1.test' /tmp/zapret2.d/autotune.log && grep -q '^#sites|tls|2|2|--payload=tls_client_hello --lua-desync=multisplit:pos=2$' /tmp/zapret2.d/autotune.res && grep -q 'all 2 domains opened: --payload=tls_client_hello --lua-desync=multisplit:pos=2' /tmp/zapret2.d/autotune.log && grep -q '^tls|0|1|0|blockcheck|--lua-desync=drop$' /tmp/zapret2.d/autotune.res && grep -q '^#sites|tls|0|2|--lua-desync=drop$' /tmp/zapret2.d/autotune.res"
grep '^#browser|' /tmp/zapret2.d/autotune.res | cut -c1-110 | sed 's/^/    /'
check "browser-like check: a ClientHello like Chrome's reaches the sites through the re-checked strategies" "grep -q '^#browser|tls|2|2|--' /tmp/zapret2.d/autotune.res && ! grep '^#browser|' /tmp/zapret2.d/autotune.res | grep -qv '^#browser|tls|2|2|' && grep -q 'browser-like: 2/2' /tmp/zapret2.d/autotune.log && ! grep -q '^Terminated' /tmp/zapret2.d/autotune.log"
check "like a player: 8 connections at once through the re-checked strategies (these servers close after every answer: nothing to hold)" "grep -q '^#player|tls|8|8|0|0|--payload=tls_client_hello --lua-desync=multisplit:pos=2\$' /tmp/zapret2.d/autotune.res && grep -q 'Player-like check on: 8 connections at once' /tmp/zapret2.d/autotune.log && grep -q 'burst: 8/8' /tmp/zapret2.d/autotune.log"
check "ranking: all sites opened first" "head -n 1 /tmp/zapret2.d/autotune.res | grep -q '^tls|' && s1=\$(head -n 1 /tmp/zapret2.d/autotune.res | cut -d'|' -f6-) && grep -qxF \"#sites|tls|2|2|\$s1\" /tmp/zapret2.d/autotune.res"
FC_CUR=$(awk -F'|' '$2 == "tls" && $5 == "current" { print $1 }' /tmp/zapret2.d/autotune/queue)
FC_N=$(grep -o 'measuring re-check alone: [0-9]* of' /tmp/zapret2.d/autotune.log | awk -v C="$FC_CUR" '$4 != C' | wc -l)
echo "    re-checked besides the strategy in use: $FC_N; $(head -n 1 /tmp/zapret2.d/autotune.log | grep -o 'final=[^ ]*')"
check "final checks: the number given for the profile (tls:2) re-checked; 0, 51, x, an unknown profile refused" "head -n 1 /tmp/zapret2.d/autotune.log | grep -q 'method=seq final=tls:2,quic:7' && [ -n '$FC_CUR' ] && [ $FC_N -ge 1 ] && [ $FC_N -le 2 ] && for v in 0 tls:0 tls:51 tls:x x:3 'tls:3,'; do $AT start tls at1.test - - quick 1 0 1 blockcheck - fast autotune '' \"\$v\" | grep -q 'final checks must be 1..50' || exit 1; done"
AUTOTUNE_BC_LIST=/tmp/at-bclist.txt AUTOTUNE_RESTART=true AUTOTUNE_CURL_OPT=-k AUTOTUNE_1620_HOSTS='at1.test stall.test' 	$AT start tls at1.test,at2.test - - quick 2 60 1 blockcheck - fast >/dev/null 2>&1
i=0; while ! grep -q 'check alone' /tmp/zapret2.d/autotune.log && [ $i -lt 120 ]; do sleep 1; i=$((i+1)); done
AUTOTUNE_RESTART=true $AT abort > /tmp/at-a2.log 2>&1
check "abort keeps what was measured" "grep -q 'partial results: [1-9]' /tmp/at-a2.log && grep -q '^#partial|' /tmp/zapret2.d/autotune.res && grep -q '^tls|0|1|0|blockcheck|--lua-desync=drop$' /tmp/zapret2.d/autotune.res"
check "aborted, nothing left behind" "$AT status | grep -q 'state: aborted' && ! nft list table inet zapret2_autotune && ! pgrep -f 'qnum=41999'"
echo "$STUB_IP d1.test d2.test d3.test d4.test d5.test d6.test d7.test d8.test d9.test" >> /etc/hosts
printf 'tls|%s\n' '--out-range=-s34228 --in-range=-s5556 --lua-desync=circular:fails=1 --in-range=x --payload=tls_client_hello --lua-desync=drop:strategy=1 --lua-desync=multisplit:pos=2:strategy=2' > /tmp/at-circ.txt
D11=at1.test,at2.test,d1.test,d2.test,d3.test,d4.test,d5.test,d6.test,d7.test,d8.test,d9.test
AUTOTUNE_TMO=8 AUTOTUNE_BC_LIST=/tmp/at-circ.txt AUTOTUNE_CURL_OPT=-k AUTOTUNE_1620_HOSTS= $AT start tls $D11 - - quick 3 0 1 blockcheck - seq > /tmp/at-circ.log 2>&1
i=0; while $AT status | grep -q 'state: running' && [ $i -lt 120 ]; do sleep 1; i=$((i+1)); done
grep 'circular' /tmp/zapret2.d/autotune.res | head -n 2 | cut -c1-110 | sed 's/^/    /'
check "11 domains accepted; circular: hosts move from a failing strategy to the next one" "grep -q 'autotune started' /tmp/at-circ.log && grep -q '^tls|33|33|[0-9]*|blockcheck|.*lua-desync=circular:fails=1 .*drop:strategy=1 .*multisplit:pos=2:strategy=2' /tmp/zapret2.d/autotune.res"
uci set zapret2.config.NFQWS2_OPT="--name=own_tls --filter-tcp=443 --filter-l7=tls --hostlist-domains=at1.test,at2.test --payload=tls_client_hello --lua-desync=drop --new
$ATOPT"; uci commit zapret2
$LUCI/safe-apply.sh apply 0 sync >/dev/null 2>&1
$AT profiles > /tmp/at-own.txt 2>&1; sed 's/^/    /' /tmp/at-own.txt | cut -c1-140
check "own profiles listed: only the extra TLS one" "[ \$(wc -l < /tmp/at-own.txt) = 1 ] && grep -q '^p1|tls|--name=own_tls --filter-tcp=443 --filter-l7=tls --hostlist-domains=at1.test,at2.test\$' /tmp/at-own.txt"
check "actions of an own profile" "$AT actions | grep -q '^p1|--payload=tls_client_hello --lua-desync=drop\$' && $AT actions | grep -q '^tls|.*fakedsplit'"
check "own profile without domains refused" "$AT start p1 - - - quick 1 0 1 blockcheck - seq autotune | grep -q 'no domains for the profile p1'"
check "own profile that is not TLS/QUIC refused" "$AT start p5 - - - quick 1 0 1 blockcheck - seq autotune p5:at1.test | grep -q 'no TLS or QUIC profile number 5'"
check "bad own profile list refused" "$AT start p1 - - - quick 1 0 1 blockcheck - seq autotune 'p1:at1.test;id' | grep -q 'bad list of own profiles'"
AUTOTUNE_BC_LIST=/tmp/at-bclist.txt AUTOTUNE_CURL_OPT=-k AUTOTUNE_1620_HOSTS= $AT start p1 - - - quick 1 0 1 blockcheck - seq autotune p1:at1.test,at2.test > /tmp/at-own.log 2>&1
i=0; while $AT status | grep -q 'state: running' && [ $i -lt 120 ]; do sleep 1; i=$((i+1)); done
grep '^p1|' /tmp/zapret2.d/autotune.res | head -n 3 | cut -c1-110 | sed 's/^/    /'
check "own profile measured on its domains" "grep -q 'autotune started' /tmp/at-own.log && grep -qE '^p1\|(6\|6|2\|2)\|[0-9]*\|blockcheck\|--payload=tls_client_hello --lua-desync=multisplit:pos=2\$' /tmp/zapret2.d/autotune.res && grep -q '^p1|6|6|' /tmp/zapret2.d/autotune.res && grep -q '^p1|0|[0-9]*|[0-9]*|.*--lua-desync=drop\$' /tmp/zapret2.d/autotune.res && ! grep -q '^tls|' /tmp/zapret2.d/autotune.res"
$AT render p1 '--payload=tls_client_hello --lua-desync=multisplit:pos=2' > /tmp/at-own-r.txt 2>&1
check "render pN replaces that profile only" "grep 'own_tls' /tmp/at-own-r.txt | grep -q 'hostlist-domains=at1.test,at2.test --payload=tls_client_hello --lua-desync=multisplit:pos=2' && grep -q fakedsplit /tmp/at-own-r.txt && grep 'google' /tmp/at-own-r.txt | grep -q 'multidisorder:pos=1,midsld' && [ \$(grep -c -- '--new' /tmp/at-own-r.txt) = 4 ]"
uci set zapret2.config.NFQWS2_OPT="$ATOPT"; uci commit zapret2
$LUCI/safe-apply.sh apply 0 sync >/dev/null 2>&1
check "no own profiles in the standard config" "[ -z \"\$($AT profiles)\" ]"
uci set zapret2.config.NFQWS2_OPT="--name=rng --filter-tcp=1-65535 --filter-l7=tls --hostlist-domains=a.test --payload=tls_client_hello --lua-desync=drop --new
--name=rngu --filter-udp=400-500 --hostlist-domains=a.test --payload=quic_initial --lua-desync=drop --new
$ATOPT"
check "a port range with 443 in it is a TLS/QUIC profile" "$AT profiles | grep -q '^p1|tls|--name=rng ' && $AT profiles | grep -q '^p2|quic|--name=rngu '"
uci revert zapret2
check "punycode domains accepted" "$AT start p9 - - - quick 1 0 1 blockcheck - seq autotune 'p9:xn--80ak6aa92e.xn--p1ai' | grep -q 'no TLS or QUIC profile number 9'"
check "more than 24 domains refused" "$AT start tls \$(i=0; while [ \$i -lt 25 ]; do printf 'x%d.test,' \$i; i=\$((i+1)); done | sed 's/,\$//') - - quick 1 0 1 blockcheck - seq | grep -q 'bad domain list'"
grep -q 'hold.test' /etc/hosts || echo "$STUB_IP hold.test holdcut.test
$STUB_SILENT silent.test
$STUB_NEAR near.test
$STUB_HARD hard.test" >> /etc/hosts
AUTOTUNE_BC_LIST=/tmp/at-bclist.txt AUTOTUNE_CURL_OPT=-k AUTOTUNE_HOLD=6 AUTOTUNE_1620_HOSTS= AUTOTUNE_HARD_LIST='tls|hold.test' \
	AUTOTUNE_HARDMIX=1 AUTOTUNE_HARDMIX_PAUSE=0 AUTOTUNE_HARDMIX_MAX=24 $AT start tls hold.test,holdcut.test - - quick 2 0 1 blockcheck - seq >/dev/null 2>&1
i=0; while ! $AT status | grep -q 'state: finished' && [ $i -lt 240 ]; do sleep 1; i=$((i+1)); done
grep -E '^#(player|hard|hardn|dead)\|' /tmp/zapret2.d/autotune.res | cut -c1-110 | sed 's/^/    /'; grep 'filtered\|Player-like\|held:' /tmp/zapret2.d/autotune.log | cut -c1-200 | sed 's/^/    /'
cp /tmp/zapret2.d/autotune.res /tmp/at-hold.res; cp /tmp/zapret2.d/autotune.log /tmp/at-hold.log
AUTOTUNE_BC_LIST=/tmp/at-bclist.txt AUTOTUNE_CURL_OPT=-k AUTOTUNE_1620_HOSTS= AUTOTUNE_PLAYER=0 AUTOTUNE_TMO=3 $AT start tls at1.test,silent.test,hard.test,near.test - - quick 1 0 1 blockcheck - seq >/dev/null 2>&1
i=0; while ! $AT status | grep -q 'state: finished' && [ $i -lt 240 ]; do sleep 1; i=$((i+1)); done
grep -E '^#(hard|dead)\|' /tmp/zapret2.d/autotune.res | sed 's/^/    /'
check "hard servers: silence under a neutral name without bypass = filtered by address, the closed neighbours of its /24 too; a refused connection elsewhere is not" "grep -qx '#hard|tls|silent.test,near.test' /tmp/zapret2.d/autotune.res && grep -q 'NOTE: tls: no answer without bypass even under the name iana.org' /tmp/zapret2.d/autotune.log && ! grep -q '^#player' /tmp/zapret2.d/autotune.res"
if grep -q 'no held connection' /tmp/at-hold.log; then
	check "held connection: skipped with a note when curl cannot pace requests" "grep -q '^#player|tls|8|8|0|0|' /tmp/at-hold.res"
else
	check "held connection: the one that keeps answering passes, the one cut in the middle is a break" "grep -q '^#player|tls|8|8|1|2|--payload=tls_client_hello --lua-desync=multisplit:pos=2\$' /tmp/at-hold.res && grep -q 'held: 1/2' /tmp/at-hold.log"
fi
grep -q ' dpi.test' /etc/hosts || echo "$STUB_IP dpi.test" >> /etc/hosts
AUTOTUNE_PRE=1 AUTOTUNE_NEUTRAL_SNI=at1.test AUTOTUNE_BC_LIST=/tmp/at-bclist.txt AUTOTUNE_CURL_OPT=-k AUTOTUNE_1620_HOSTS= AUTOTUNE_PLAYER=0 AUTOTUNE_TMO=3 \
	$AT start tls at2.test,silent.test,hard.test,dpi.test - - quick 1 0 1 blockcheck - seq >/dev/null 2>&1
i=0; while ! $AT status | grep -q 'state: finished' && [ $i -lt 240 ]; do sleep 1; i=$((i+1)); done
grep -E '^#pre' /tmp/zapret2.d/autotune.res | sed 's/^/    /'
check "before the run: each domain without zapret2 classified - open, blocked by name, filtered by address, refusing; the control first" "grep -qx '#prectl|ok|2|2' /tmp/zapret2.d/autotune.res && grep -qx '#pre|tls|open|at2.test' /tmp/zapret2.d/autotune.res && grep -qx '#pre|tls|name|dpi.test' /tmp/zapret2.d/autotune.res && grep -qx '#pre|tls|addr|silent.test' /tmp/zapret2.d/autotune.res && grep -qx '#pre|tls|refused|hard.test' /tmp/zapret2.d/autotune.res"
check "before the run: the server filtered by address is taken out - not probed by any candidate, not counted, named in the log" "! cat /tmp/zapret2.d/autotune/probe.* 2>/dev/null | grep -q silent.test && ! grep -q '^#hard|tls|.*silent' /tmp/zapret2.d/autotune.res && grep -q 'NOTE: tls: filtered by address (silent without zapret2 under any name): taken out of the run, not probed: silent.test' /tmp/zapret2.d/autotune.log && cat /tmp/zapret2.d/autotune/probe.* | grep -q '^dpi.test '"
rm -rf /tmp/atyt; mkdir -p /tmp/atyt
echo '{"url":"https://rr2---sn-tsta-x1.googlevideo.com/videoplayback?expire=1&mn=sn-tsta-x1%2Csn-tstb&ms=au"}' > /tmp/atyt/player
grep -q ' www.youtube.com' /etc/hosts || echo "$STUB_IP www.youtube.com" >> /etc/hosts
for i in 1 2 3; do
	grep -q " rr$i---sn-tsta-x1.googlevideo.com" /etc/hosts || echo "$STUB_IP rr$i---sn-tsta-x1.googlevideo.com" >> /etc/hosts
	grep -q " rr$i---sn-tstb.googlevideo.com" /etc/hosts || echo "$STUB_SILENT rr$i---sn-tstb.googlevideo.com" >> /etc/hosts
done
AUTOTUNE_PRE=1 AUTOTUNE_NEUTRAL_SNI=at1.test DIAG_YT_TEST=/tmp/atyt DIAG_NFQ_CHECK=true DIAG_SC_WAIT=1 AUTOTUNE_BC_LIST=/tmp/at-bclist.txt AUTOTUNE_CURL_OPT=-k AUTOTUNE_1620_HOSTS= AUTOTUNE_PLAYER=0 AUTOTUNE_TMO=3 \
	$AT start tls www.youtube.com - - quick 1 0 1 blockcheck - seq >/dev/null 2>&1
i=0; while ! $AT status | grep -q 'state: finished' && [ $i -lt 240 ]; do sleep 1; i=$((i+1)); done
grep -E '^#(pre-yt|sc)' /tmp/zapret2.d/autotune.res | sed 's/^/    /'
check "a run on YouTube: its video servers added (the cache), the filtered one left out; the cache measured against Google, the switch followed" "grep -qx '#pre-yt|tls|added|rr1---sn-tsta-x1.googlevideo.com' /tmp/zapret2.d/autotune.res && grep -qx '#pre-yt|tls|addr|rr1---sn-tstb.googlevideo.com' /tmp/zapret2.d/autotune.res && grep -qx '#sc|2|2|0|2|off|off|autotune' /tmp/zapret2.d/autotune.res && ! cat /tmp/zapret2.d/autotune/probe.* | grep -q 'sn-tstb' && cat /tmp/zapret2.d/autotune/probe.* | grep -q '^rr1---sn-tsta-x1.googlevideo.com '"
AUTOTUNE_PRE=1 AUTOTUNE_NEUTRAL_SNI=at1.test DIAG_YT_TEST=/tmp/atyt DIAG_NFQ_CHECK=true DIAG_SC_WAIT=1 AUTOTUNE_BC_LIST=/tmp/at-bclist.txt AUTOTUNE_CURL_OPT=-k AUTOTUNE_1620_HOSTS= AUTOTUNE_PLAYER=0 AUTOTUNE_TMO=3 \
	$AT start tls www.youtube.com - - quick 1 0 1 blockcheck - seq autotune '' 3 nogv > /tmp/at-nogv.log 2>&1
i=0; while ! $AT status | grep -q 'state: finished' && [ $i -lt 240 ]; do sleep 1; i=$((i+1)); done
check "a run on YouTube with the *.googlevideo.com box off (start argument 16 nogv): no video server asked for or added, the run itself goes on" "grep -q 'autotune started' /tmp/at-nogv.log && ! grep -q '^#pre-yt' /tmp/zapret2.d/autotune.res && ! grep -q 'video servers' /tmp/zapret2.d/autotune.log && ! cat /tmp/zapret2.d/autotune/probe.* 2>/dev/null | grep -q googlevideo && grep -q '^#pre|tls|' /tmp/zapret2.d/autotune.res"
$AT start tls www.youtube.com - - quick 1 0 1 blockcheck - seq autotune '' 3 nogv extra > /tmp/at-nogv2.log 2>&1; r17=$?
check "start: a 17th argument is refused" "[ $r17 != 0 ]"
rm -rf /tmp/atyt
check "hard servers: not among the sites a strategy has to open (1 of the 2 domains is left)" "grep -q '^#sites|tls|[01]|1|--payload=tls_client_hello --lua-desync=multisplit:pos=2\$' /tmp/at-hold.res && ! grep -q '^#sites|tls|[0-9]*|2|' /tmp/at-hold.res"
check "hard servers: their attempts are counted apart for every strategy" "grep -q '^#hard|tls|hold.test\$' /tmp/at-hold.res && grep -q '^#hardn|tls|[1-9][0-9]*|[1-9][0-9]*|--payload=tls_client_hello --lua-desync=multisplit:pos=2\$' /tmp/at-hold.res"
grep -E '^#hardmix' /tmp/at-hold.res | cut -c1-120 | sed 's/^/    /'; grep -A 5 '^side by side on' /tmp/at-hold.log | cut -c1-160 | sed 's/^/    /'
HMR=$(sed -n 's/^#hardmixr|tls|\([0-9]*\)|.*/\1/p' /tmp/at-hold.res); HMN=$(grep -c '^#hardmix|' /tmp/at-hold.res)
check "side by side: control, the strategy in use and the finalists measured together on the filtered server ($HMN strategies, $HMR rounds)" "[ \"$HMR\" -ge 6 ] && [ \"$HMN\" -ge 3 ] && grep -q '^side by side on 1 filtered servers (hold.test): $(( HMN - 1 )) strategies and no bypass' /tmp/at-hold.log && grep -qx '#hardmixr|tls|$HMR|$HMR|1|$(( HMR * HMN ))|hard' /tmp/at-hold.res && grep -q '^#hardmix|tls|$HMR|$HMR|[0-9]*|[0-9]*|[0-9]*|0|0|1.0000|cand|--payload=tls_client_hello --lua-desync=multisplit:pos=2\$' /tmp/at-hold.res && grep -q '^#hardmix|tls|$HMR|$HMR|.*|control|' /tmp/at-hold.res && grep -q '^#hardmix|tls|$HMR|$HMR|.*|current|' /tmp/at-hold.res"
check "side by side: the best finalist with fake packets is measured too, a strategy that opened nothing is not" "[ \$(grep -cE '^#hardmix\|tls\|.*\|cand\|.*--lua-desync=(fake|fakedsplit|fakeddisorder|hostfakesplit|syndata|rst)([: ]|\$)' /tmp/at-hold.res) = 1 ] && ! grep -q '^#hardmix|tls|.*--lua-desync=drop' /tmp/at-hold.res"
check "side by side: nothing left behind (test nfqws2, nft table)" "! nft list tables | grep -q zapret2_autotune && ! pgrep -f 'qnum=$(( 41000 + 998 ))' >/dev/null"
rm -rf /tmp/atfk; mkdir -p /tmp/atfk
printf '%s|' 1 tls x a.test catalog > /tmp/atfk/queue; echo '--payload=tls_client_hello --lua-desync=fake:blob=fake_default_tls:tcp_md5 --lua-desync=multisplit:pos=1' >> /tmp/atfk/queue
printf '%s|' 2 tls x a.test catalog >> /tmp/atfk/queue; echo '--payload=tls_client_hello --lua-desync=multisplit:pos=2' >> /tmp/atfk/queue
printf '%s|' 3 tls x a.test catalog >> /tmp/atfk/queue; echo '--payload=tls_client_hello --lua-desync=hostfakesplit' >> /tmp/atfk/queue
echo 'a.test ok 50' > /tmp/atfk/probe.1; echo 'a.test ok 90' > /tmp/atfk/probe.2; echo 'a.test ok 40' > /tmp/atfk/probe.3
RF=$(AUTOTUNE_TEST=1 $AT _rank /tmp/atfk tls)
echo "    order: $RF"; grep -v '^#' /tmp/atfk/res | cut -c1-110 | sed 's/^/    /'
check "the same result: the strategy without fake packets is listed and checked first, then by speed" "[ \"\$RF\" = '2 3 1 ' ] && [ \"\$(grep -v '^#' /tmp/atfk/res | head -n 1 | grep -c 'multisplit:pos=2\$')\" = 1 ] && [ \"\$(grep -v '^#' /tmp/atfk/res | sed -n 2p | grep -c hostfakesplit)\" = 1 ]"
rm -rf /tmp/atfk
AUTOTUNE_CURL_OPT=-k AUTOTUNE_PLAYER=0 $AT start tls at1.test,stall.test - - quick 1 60 1 catalog-plugin - fast >/dev/null 2>&1
i=0; while ! $AT status | grep -q 'state: finished' && [ $i -lt 240 ]; do sleep 1; i=$((i+1)); done
grep 'NOTE: tls: none of\|checked, ' /tmp/zapret2.d/autotune.log | cut -c1-160 | sed 's/^/    /'; grep '^#dead' /tmp/zapret2.d/autotune.res | sed 's/^/    /'
check "final checks: a domain nothing opens every time stops being required after 3 strategies, the checks end early" "grep -q 'NOTE: tls: none of the 3 checked strategies opens every time: stall.test; not required from the rest' /tmp/zapret2.d/autotune.log && [ \$(grep -c 'measuring check alone' /tmp/zapret2.d/autotune.log) -le 6 ] && grep -qx '#dead|tls|stall.test' /tmp/zapret2.d/autotune.res && ! grep -q 'worked every time; stopping' /tmp/zapret2.d/autotune.log"
mkdir -p /tmp/atcf
printf '%s|' 1 tls x a.test,b.test catalog > /tmp/atcf/queue; echo '--payload=tls_client_hello --lua-desync=multisplit:pos=1' >> /tmp/atcf/queue
printf '%s|' 2 tls x a.test,b.test catalog >> /tmp/atcf/queue; echo '--payload=tls_client_hello --lua-desync=multisplit:pos=2' >> /tmp/atcf/queue
printf '%s\n' 'a.test ok 50' 'a.test ok 50' 'a.test ok 50' 'b.test ok 50' 'b.test fail' 'b.test ok 50' > /tmp/atcf/probe.1
printf '%s\n' 'a.test ok 50' 'b.test ok 50' > /tmp/atcf/probe.2
echo 1 > /tmp/atcf/confirmed
AUTOTUNE_TEST=1 $AT _rank /tmp/atcf tls >/dev/null
grep -v '^#' /tmp/atcf/res | cut -c1-110 | sed 's/^/    /'
check "the re-checked strategy is listed first, above one measured once that opened more sites" "[ \"\$(grep -v '^#' /tmp/atcf/res | head -n 1 | grep -c 'multisplit:pos=1\$')\" = 1 ] && grep -q '^#sites|tls|1|2|.*pos=1\$' /tmp/atcf/res && grep -q '^#sites|tls|2|2|.*pos=2\$' /tmp/atcf/res"
rm -rf /tmp/atcf
rm -rf /tmp/atpen; mkdir -p /tmp/atpen
AU='--payload=tls_client_hello --lua-desync=fake:blob=fake_default_tls:ip_autottl=-4,3-20'
PL='--payload=tls_client_hello --lua-desync=multisplit:pos=2'
printf '%s\n' "1|google|x|a.test|catalog|$AU" "2|google|x|a.test|catalog|$PL" "3|tls|x|a.test|catalog|$AU" "4|tls|x|a.test|catalog|$PL" > /tmp/atpen/queue
for i in 1 3; do printf '%s\n' 'a.test ok 50' 'a.test ok 50' > /tmp/atpen/probe.$i; done
for i in 2 4; do echo 'a.test ok 90' > /tmp/atpen/probe.$i; done
RG=$(AUTOTUNE_TEST=1 $AT _rank /tmp/atpen google); RT=$(AUTOTUNE_TEST=1 $AT _rank /tmp/atpen tls)
echo "    order google: $RG tls: $RT"; grep -v '^#' /tmp/atpen/res | cut -c1-110 | sed 's/^/    /'
check "google: a strategy with ip_autottl is listed and checked last, other profiles rank it by its numbers" "[ \"\$RG\" = '2 1 ' ] && [ \"\$RT\" = '3 4 ' ] && [ \"\$(grep '^google|' /tmp/atpen/res | head -n 1 | grep -c multisplit)\" = 1 ] && [ \"\$(grep '^tls|' /tmp/atpen/res | head -n 1 | grep -c autottl)\" = 1 ]"
check "the ranking test verb is closed to the pages" "! $AT _rank /tmp/atpen google >/dev/null 2>&1"
rm -rf /tmp/atpen
rm -rf /tmp/atpen; mkdir -p /tmp/atpen
FK='--payload=tls_client_hello --lua-desync=fake:blob=fake_default_tls:tcp_ack=-66000:tcp_ts_up --lua-desync=fakeddisorder:pos=1'
printf '%s\n' "1|google|x|a.test|catalog|$FK" "2|google|x|a.test|catalog|$PL" "3|tls|x|a.test|catalog|$FK" "4|tls|x|a.test|catalog|$PL" > /tmp/atpen/queue
for i in 1 3; do printf '%s\n' 'a.test ok 50' 'a.test ok 50' > /tmp/atpen/probe.$i; done
for i in 2 4; do echo 'a.test ok 90' > /tmp/atpen/probe.$i; done
RG=$(AUTOTUNE_TEST=1 $AT _rank /tmp/atpen google); RT=$(AUTOTUNE_TEST=1 $AT _rank /tmp/atpen tls)
echo "    order google: $RG tls: $RT"
check "google: a strategy with fake packets is ranked by its numbers like in other profiles" "[ \"\$RG\" = '1 2 ' ] && [ \"\$RT\" = '3 4 ' ] && [ \"\$(grep '^google|' /tmp/atpen/res | head -n 1 | grep -c fakeddisorder)\" = 1 ] && [ \"\$(grep '^tls|' /tmp/atpen/res | head -n 1 | grep -c fakeddisorder)\" = 1 ]"
rm -rf /tmp/atpen
rm -rf /tmp/athm; mkdir -p /tmp/athm
printf '%s\n' '1|10|control|--payload=tls_client_hello --lua-desync=pass' "2|11|current|$PL" '3|12|cand|--payload=tls_client_hello --lua-desync=multidisorder_legacy:pos=6,midsld+2' '4|13|cand|--payload=tls_client_hello --lua-desync=multisplit:pos=3' > /tmp/athm/hm.in
printf 'n1 1.1.1.1\nn2 1.1.1.2\n' > /tmp/athm/hm.nodes
r=1; while [ $r -le 22 ]; do
	if [ $r -le 20 ]; then
		echo "$r 1 silent 0" >> /tmp/athm/hm.res; echo "$r 3 ok 200" >> /tmp/athm/hm.res
		if [ $r -le 10 ]; then echo "$r 2 ok 300" >> /tmp/athm/hm.res; echo "$r 4 ok 1200" >> /tmp/athm/hm.res
		else echo "$r 2 silent 0" >> /tmp/athm/hm.res; echo "$r 4 notcp 0" >> /tmp/athm/hm.res; fi
	else
		for i in 1 2 3 4; do echo "$r $i silent 0" >> /tmp/athm/hm.res; done
	fi
	r=$((r + 1))
done
AUTOTUNE_TEST=1 $AT _hmstat /tmp/athm google > /tmp/athm/out 2>&1; sed 's/^/    /' /tmp/athm/out | cut -c1-120
check "side by side: wins and losses per round against the strategy in use, the chance of luck, the expected delay of a player" "grep -qx '#hardmix|google|20|22|20|200|690|10|0|0.0010|cand|--payload=tls_client_hello --lua-desync=multidisorder_legacy:pos=6,midsld+2' /tmp/athm/out && grep -qx '#hardmix|google|10|22|10|300|3245|0|0|1.0000|current|$PL' /tmp/athm/out && grep -q '^#hardmix|google|0|22|0|0|5400|0|10|0.0010|control|' /tmp/athm/out && grep -q '^#hardmix|google|10|22|0|1200|4145|0|0|1.0000|cand|' /tmp/athm/out"
check "side by side: a round nobody got through is a closed filter (22 rounds, 20 with an answer)" "grep -qx '#hardmixr|google|22|20|2|88|hard' /tmp/athm/out"
check "side by side: a clear winner ends the rounds early, equal ones do not" "[ \"\$(AUTOTUNE_TEST=1 $AT _hmstat /tmp/athm google stop)\" = stop ] && grep -v '^. 3 ' /tmp/athm/hm.res > /tmp/athm/r2 && mv /tmp/athm/r2 /tmp/athm/hm.res && sed -i '/|12|cand|/d' /tmp/athm/hm.in && [ \"\$(AUTOTUNE_TEST=1 $AT _hmstat /tmp/athm google stop)\" = go ]"
check "the side by side test verbs are closed to the pages" "! $AT _hmstat /tmp/athm google >/dev/null 2>&1 && ! $AT _hmnodes /tmp/athm google >/dev/null 2>&1"
rm -rf /tmp/athm; mkdir -p /tmp/athm
echo 'google|rr1---sn-tst1.googlevideo.com' > /tmp/athm/hard
i=1; while [ $i -le 8 ]; do
	case $i in 3) ip=10.99.0.3 ;; 8) ip=127.0.3.1 ;; *) ip=127.0.3.$i ;; esac
	echo "$ip rr$i---sn-tst1.googlevideo.com" >> /etc/hosts; i=$((i + 1))
done
AUTOTUNE_TEST=1 $AT _hmnodes /tmp/athm google rr2---sn-xgu1-304e.googlevideo.com rr2---sn-tst1.googlevideo.com > /tmp/athm/out 2>&1; sed 's/^/    /' /tmp/athm/out
check "side by side servers: rr1..rr8 of the cluster in the /24 of the hard one, one per address" "[ \$(grep -c 'googlevideo.com 127.0.3.' /tmp/athm/out) = 6 ] && grep -qx 'rr1---sn-tst1.googlevideo.com 127.0.3.1' /tmp/athm/out && ! grep -q '10.99.0.3\|rr8---' /tmp/athm/out"
check "the provider's video servers (sn-<code>-<code>) are told from Google's own" "grep -qx 'isp rr2---sn-xgu1-304e.googlevideo.com' /tmp/athm/out && ! grep -q 'isp rr2---sn-tst1' /tmp/athm/out"
rm -rf /tmp/athm
{ i=1; while [ $i -le 8 ]; do echo "tls|--payload=tls_client_hello --lua-desync=multisplit:pos=$i"; i=$((i + 1)); done
  for i in tls_client_hello known all; do echo "tls|--payload=$i --lua-desync=drop"; done; echo "tls|--lua-desync=drop"; } > /tmp/at-famlist.txt
AUTOTUNE_FAMILY=1 AUTOTUNE_FAMILY_MIN=5 AUTOTUNE_FAMILY_REP=2 AUTOTUNE_BC_LIST=/tmp/at-famlist.txt AUTOTUNE_CURL_OPT=-k AUTOTUNE_PLAYER=0 AUTOTUNE_BROWSER=0 AUTOTUNE_CONFIRM=1 \
	$AT start tls at1.test,at2.test - - force 1 0 1 blockcheck - fast >/dev/null 2>&1
i=0; while ! $AT status | grep -q 'state: finished' && [ $i -lt 240 ]; do sleep 1; i=$((i+1)); done
grep -E 'scan by families|families with an answer|left out|candidates scanned' /tmp/zapret2.d/autotune.log | cut -c1-160 | sed 's/^/    /'
check "families first: samples of every family, then only the families that answered" "grep -qE '^scan by families \\(tls\\): [0-9]+ candidates of [0-9]+ families' /tmp/zapret2.d/autotune.log && grep -q 'NOTE: tls: 2 candidates left out' /tmp/zapret2.d/autotune.log && grep -q 'multisplit:pos=7\$' /tmp/zapret2.d/autotune/queue && [ \$(grep -c -- '--lua-desync=drop\$' /tmp/zapret2.d/autotune/queue) = 2 ]"
AUTOTUNE_FAMILY=0 AUTOTUNE_FAMILY_MIN=5 AUTOTUNE_BC_LIST=/tmp/at-famlist.txt AUTOTUNE_CURL_OPT=-k AUTOTUNE_PLAYER=0 AUTOTUNE_BROWSER=0 AUTOTUNE_CONFIRM=1 \
	$AT start tls at1.test,at2.test - - force 1 0 1 blockcheck - fast >/dev/null 2>&1
i=0; while ! $AT status | grep -q 'state: finished' && [ $i -lt 240 ]; do sleep 1; i=$((i+1)); done
check "families first: switched off = every candidate scanned" "! grep -q 'scan by families' /tmp/zapret2.d/autotune.log && [ \$(grep -c -- '--lua-desync=drop\$' /tmp/zapret2.d/autotune/queue) = 4 ] && grep -q 'NOTE: all [0-9]* candidates scanned' /tmp/zapret2.d/autotune.log"
rm -f /tmp/at-famlist.txt
printf '#!/bin/sh\nsed -i "s/^%s at1.test at2.test stall.test/%s at1.test at2.test stall.test/" /etc/hosts\n' "$STUB_IP" "$STUB_SILENT" > /tmp/drift-hook.sh; chmod +x /tmp/drift-hook.sh
AUTOTUNE_HARDMIX=1 AUTOTUNE_HARDMIX_PAUSE=0 AUTOTUNE_HARDMIX_MAX=24 AUTOTUNE_DRIFT=1 AUTOTUNE_DRIFT_HOOK=/tmp/drift-hook.sh AUTOTUNE_BC_LIST=/tmp/at-bclist.txt AUTOTUNE_CURL_OPT=-k AUTOTUNE_PLAYER=0 AUTOTUNE_BROWSER=0 AUTOTUNE_TMO=3 \
	$AT start tls at1.test,at2.test - - quick 1 0 1 blockcheck - fast >/dev/null 2>&1
i=0; while ! $AT status | grep -q 'state: finished' && [ $i -lt 240 ]; do sleep 1; i=$((i+1)); done
sed -i "s/^$STUB_SILENT at1.test at2.test stall.test/$STUB_IP at1.test at2.test stall.test/" /etc/hosts
grep -E '^#(hardmixr|drift)' /tmp/zapret2.d/autotune.res | sed 's/^/    /'; grep -E 'side by side on|filter changed' /tmp/zapret2.d/autotune.log | cut -c1-200 | sed 's/^/    /'
check "side by side for a profile without filtered servers: on its blocked sites (both of them)" "grep -qE '^#hardmixr\\|tls\\|[0-9]+\\|[0-9]+\\|2\\|[0-9]+\\|sites\$' /tmp/zapret2.d/autotune.res && grep -q '^side by side on 2 blocked sites (at1.test, at2.test)' /tmp/zapret2.d/autotune.log && grep -q '^#hardmix|tls|.*|current|' /tmp/zapret2.d/autotune.res"
check "drift: the strategy in use opens nothing at the very end - noted with both counts, the ranking keeps its first measuring" "grep -qE '^#drift\\|tls\\|[1-9][0-9]*\\|[1-9][0-9]*\\|0\\|[1-9][0-9]*\$' /tmp/zapret2.d/autotune.res && grep -q 'NOTE: tls: the filter changed during the run' /tmp/zapret2.d/autotune.log && grep -qE '^tls\\|[1-9][0-9]*\\|[0-9]+\\|[0-9]+\\|current\\|' /tmp/zapret2.d/autotune.res"
check "side by side and drift leave nothing behind" "! nft list tables | grep -q zapret2_autotune && ! pgrep -f 'fwmark=0x08000000' >/dev/null"
AUTOTUNE_GUARD_DELAYS="1 2" AUTOTUNE_CURL_OPT=-k $AT apply tls '--payload=tls_client_hello --lua-desync=multisplit:pos=2' > /tmp/gd.log 2>&1; rc=$?
sleep 6
G1=$(AUTOTUNE_GUARD_DELAYS="1 2" $AT guard); echo "    $(tail -n 1 /tmp/gd.log | cut -c1-120)"; echo "    $G1"
check "guard: an Apply measures its profile's blocked domains before and after; nothing got worse = ok" "[ $rc = 0 ] && grep -q '^guard: 4 of 4 connections' /tmp/gd.log && echo '$G1' | grep -qE '^#guard\\|tls\\|[0-9]+\\|4\\|4\\|4\\|4\\|2\\|2\\|ok\$'"
AUTOTUNE_GUARD_DELAYS="1 30" AUTOTUNE_CURL_OPT=-k $AT apply tls '--payload=tls_client_hello --lua-desync=multisplit:pos=3' > /tmp/gd.log 2>&1
sh /tmp/drift-hook.sh; sleep 12
G2=$(AUTOTUNE_GUARD_DELAYS="1 30" $AT guard); echo "    $G2"
sed -i "s/^$STUB_SILENT at1.test at2.test stall.test/$STUB_IP at1.test at2.test stall.test/" /etc/hosts
check "guard: the domains stop opening after the Apply = worse, with both counts" "echo '$G2' | grep -qE '^#guard\\|tls\\|[0-9]+\\|4\\|4\\|0\\|4\\|1\\|2\\|worse\$'"
$AT guard dismiss; pkill -f 'autotune.sh _guard' 2>/dev/null
check "guard: dismissed = gone; the watcher is not a page command" "[ -z \"\$($AT guard)\" ] && ! $AT _guard >/dev/null 2>&1"
uci set zapret2.config.NFQWS2_OPT="$ATOPT"; uci commit zapret2; $LUCI/safe-apply.sh apply 0 sync >/dev/null 2>&1
rm -f /tmp/drift-hook.sh /tmp/gd.log
cp /tmp/hosts.saved /etc/hosts
cp /tmp/google.saved $GL 2>/dev/null || : > $GL
}

sec_22()
{
echo
echo "================ [t+$(( $(date +%s) - T0 ))s] 22. external host lists (hostlist-ext.sh) ================"
fx_env
HOUT=/opt/zapret2/ipset/zapret-hosts-ext.txt
M=http://127.0.0.1:8099/lists
uci -q delete zapret2.config.HOSTLIST_EXT_URL
TOG=$M/toggle-$$-$(date +%s).txt     # served once, then HTTP 500
for u in $M/mixed.txt $M/hosts.gz $M/page.html $M/missing.txt $TOG "ftp://bad.example/x"; do
	uci add_list zapret2.config.HOSTLIST_EXT_URL="$u"
done
uci commit zapret2
$HX update > /tmp/hx1.log 2>&1; rc=$?
sed 's/^/    /' /tmp/hx1.log
echo "    --- result ---"; sed 's/^/    /' $HOUT
check "update reports failed sources (rc != 0)" "[ $rc != 0 ]"
check "list file written"          "[ -s $HOUT ]"
check "expected domains merged"    "( for d in example.com adguard.rule.io blocked.site wild.net dot.net www.url.host ^exact.ru a.com b.com trail.com ads.tracker.net other.org toggle-a.org; do grep -qxF \"\$d\" $HOUT || exit 1; done )"
check "subdomains folded under the parent" "! grep -q 'sub.example.com' $HOUT"
check "junk dropped (IPs, allow rules, single labels, comments, localhost)" "! grep -qE '^(1\.2\.3\.4|10\.0\.0\.0|allowed\.com|singlelabel|localhost|login\.example\.net)$|#|!|:' $HOUT"
check "no duplicates"              "[ \$(sort $HOUT | uniq -d | wc -l) = 0 ]"
check "gzip source understood"     "grep -q 'OK .*hosts.gz: 3 domains' /tmp/hx1.log"
check "HTML page rejected"         "grep -q 'FAIL .*page.html: an HTML page' /tmp/hx1.log"
check "HTTP 404 reported"          "grep -q 'FAIL .*missing.txt: download failed' /tmp/hx1.log"
check "non-http URL refused"       "grep -q 'SKIP .*ftp://bad.example' /tmp/hx1.log"
$HX status > /tmp/hxs.log
check "status: entries and failures" "grep -q '^ENTRIES=14$' /tmp/hxs.log && grep -q '^FAILED=3$' /tmp/hxs.log"
M1=$(md5sum $HOUT | cut -d' ' -f1); T1=$(date -r $HOUT +%s)
sleep 1
$HX update > /tmp/hx2.log 2>&1
check "toggle source failed now, its domains kept" "grep -q 'FAIL .*toggle-.*previous 2 domains are kept' /tmp/hx2.log && grep -qx toggle-a.org $HOUT"
check "unchanged list not rewritten (flash)" "grep -q 'list unchanged' /tmp/hx2.log && [ \$(date -r $HOUT +%s) = $T1 ]"
uci -q del_list zapret2.config.HOSTLIST_EXT_URL="$M/hosts.gz"; uci commit zapret2
$HX update > /tmp/hx3.log 2>&1
check "removed source forgotten"   "! grep -qx ads.tracker.net $HOUT && grep -qx example.com $HOUT"
uci set zapret2.config.HOSTLIST_EXT_ENABLE=1
uci set zapret2.config.HOSTLIST_EXT_SCHEDULE='0 */6 * * *'
uci commit zapret2
$LUCI/sync_config.sh >/dev/null 2>&1
check "cron task added"            "grep -q '^0 \*/6 \* \* \* /usr/libexec/zapret2-luci/hostlist-ext.sh update .*# zapret2-luci-hostlists' /etc/crontabs/root"
uci set zapret2.config.HOSTLIST_EXT_CRONTAB='* * * * *; rm -rf /'
uci commit zapret2
$LUCI/sync_config.sh >/dev/null 2>&1
check "bad cron expression falls back to the default" "grep -q '^0 4 \* \* \* /usr/libexec/zapret2-luci/hostlist-ext.sh' /etc/crontabs/root && ! grep -q 'rm -rf' /etc/crontabs/root"
check "only one cron line"         "[ \$(grep -c zapret2-luci-hostlists /etc/crontabs/root) = 1 ]"
uci set zapret2.config.HOSTLIST_EXT_ENABLE=0; uci -q delete zapret2.config.HOSTLIST_EXT_CRONTAB; uci commit zapret2
$LUCI/sync_config.sh >/dev/null 2>&1
check "cron task removed"          "! grep -q zapret2-luci-hostlists /etc/crontabs/root"
uci -q delete zapret2.config.HOSTLIST_EXT_URL; uci add_list zapret2.config.HOSTLIST_EXT_URL=http://127.0.0.1:8099/nosuch-list.txt; uci commit zapret2
rm -rf /opt/zapret2/ipset/.ext-sources; cp $HOUT /tmp/hout.keep
$HX update > /tmp/hx5.log 2>&1
tail -n 2 /tmp/hx5.log | cut -c1-140 | sed 's/^/    /'
check "every source failed: the list is not emptied" "[ -s $HOUT ] && cmp -s /tmp/hout.keep $HOUT && grep -q 'the previous list is kept' /tmp/hx5.log"
optk=$(uci -q get zapret2.config.NFQWS2_OPT)
uci -q delete zapret2.config.HOSTLIST_EXT_URL; uci set zapret2.config.NFQWS2_OPT="--filter-tcp=443 --hostlist=$HOUT --lua-desync=multisplit:pos=2"; uci commit zapret2
$HX update > /tmp/hx6.log 2>&1
check "no URL, but a profile names the list: the file stays" "[ -s $HOUT ] && grep -q 'the file is kept' /tmp/hx6.log"
uci set zapret2.config.NFQWS2_OPT="$optk"; uci commit zapret2
uci -q delete zapret2.config.HOSTLIST_EXT_URL; uci commit zapret2
$HX update > /tmp/hx4.log 2>&1
check "no URL: list removed"       "[ ! -f $HOUT ] && grep -q 'no URL configured' /tmp/hx4.log"
uci add_list zapret2.config.HOSTLIST_EXT_URL="$M/mixed.txt"; uci commit zapret2; $HX update > /dev/null 2>&1
chmod 600 $HOUT; ( umask 077; $HX update > /dev/null 2>&1 )
M1=$(ls -l $HOUT | cut -c1-10); rm -f $HOUT; ( umask 077; $HX update > /dev/null 2>&1 )
check "the list stays readable for the unprivileged nfqws2 when the update runs with umask 077 (LuCI): repaired when unchanged, right when written" "[ '$M1' = '-rw-r--r--' ] && [ \"\$(ls -l $HOUT | cut -c1-10)\" = '-rw-r--r--' ]"
uci -q delete zapret2.config.HOSTLIST_EXT_URL; uci commit zapret2; $HX update > /dev/null 2>&1
}

sec_23()
{
echo
echo "================ [t+$(( $(date +%s) - T0 ))s] 23. strategy catalogs of other projects (catalog.sh) ================"
fx_env; fx_at
CX=$LUCI/catalog.sh
CEXT=/etc/zapret2-luci/catalog-ext.txt
CREJ=/etc/zapret2-luci/catalog-ext.rejected
CBL=/etc/zapret2-luci/blobs
$AT abort >/dev/null 2>&1   # never start on top of a run left by an earlier section
export CATALOG_GH_API=http://127.0.0.1:8099/ghapi CATALOG_GH_RAW=http://127.0.0.1:8099/ghraw CATALOG_GH_GIT=http://127.0.0.1:8099/ghgit
uci -q delete zapret2.config.CATALOG_SRC; uci commit zapret2
check "no source set: the upstream sources are the default" "$CX sources | grep -q '^z2k|.*|1$' && $CX sources | grep -q '^youtubediscord|.*|local|1$'"
FLAKY=flaky-$$-$(date +%s)
for u in https://github.com/t/catalog-test https://github.com/t/$FLAKY http://127.0.0.1:8099/lists/tcp_direct.txt \
         http://127.0.0.1:8099/lists/strategies.txt https://github.com/t/no-such-repo; do
	uci add_list zapret2.config.CATALOG_SRC="$u"
done
uci commit zapret2
$CX update > /tmp/cx1.log 2>&1; rc=$?
sed 's/^/    /' /tmp/cx1.log
echo "    --- offered ---"; cut -c1-150 $CEXT | sed 's/^/    /'
check "update finished, failed sources reported (rc != 0)" "[ $rc != 0 ] && grep -q '^TLS: ' /tmp/cx1.log"
check "missing repository reported"  "grep -q 'FAIL .*no-such-repo: the GitHub tree of t/no-such-repo cannot be read' /tmp/cx1.log"
check "file not named tcp*/udp* refused" "grep -q 'FAIL .*strategies.txt: an INI catalog file name must start with tcp, udp or voice' /tmp/cx1.log"
rj() { grep -qF "$1|$2" $CREJ; }
T=catalog-test:advanced/tcp_test
check "rejected: function of another project"  "rj $T/custom_func 'unknown function: hostfakesplit_multi'"
check "rejected: luaexec (arbitrary Lua)"      "rj $T/luaexec 'luaexec: runs arbitrary Lua code'"
check "rejected: syndata, wssize (phase zero)" "rj $T/syndata 'phase-zero technique: syndata' && rj $T/wssize 'phase-zero technique: wssize'"
check "rejected: circular (orchestrator)"      "rj $T/circular 'orchestrator: circular'"
check "rejected: undeclared blob"              "rj $T/undeclared 'blob not declared by the source: tls_nowhere'"
check "accepted: blockcheck2 Lua code rewritten (luaexec, --lua-init)" "grep -q 'z2l_tls_mod:blob=fake_default_tls:mods=rnd,dupsid,padencap:to=patmod:reasm .*seqovl=#patmod:seqovl_pattern=patmod|$T/bc_luaexec\$' $CEXT && grep -q 'z2l_tls_mod:blob=fake_default_tls:mods=rnd:to=z2l_fake_default_tls_rnd .*seqovl_pattern=z2l_fake_default_tls_rnd|$T/bc_luainit\$' $CEXT"
check "seqovl=#name: a declared blob renamed, an undeclared one refused" "grep -q 'seqovl=#ext_tls_google:seqovl_pattern=ext_tls_google|$T/seqovl_len_declared\$' $CEXT && rj $T/seqovl_len_undeclared 'blob not declared by the source: tls_nowhere'"
check "rejected: declared blob without a file" "rj $T/missing_file 'blob file not in the source: lost.bin'"
check "rejected: blob over 16 KB"              "rj $T/big_blob 'blob file download failed or too large: big.bin'"
check "rejected: profile options inside"       "rj $T/filter_inside 'not a strategy option: --filter-l7' && rj $T/ipcache 'not a strategy option: --ipcache-hostname'"
check "rejected: pass only"                    "rj $T/pass 'does nothing'"
check "rejected: bad marker, hex, number, TTL" "rj $T/bad_marker 'bad marker: pos=1,middle' && rj $T/bad_hex 'bad hex blob: 0x0g' && rj $T/bad_number 'not a number: repeats=many' && rj $T/ttl_autottl_syntax 'not a TTL: ip_ttl=-1,3-20'"
check "rejected: wrong protocol functions"     "rj $T/udp_func 'UDP-only function: udplen' && rj $T/http_func 'HTTP-only function' && rj catalog-test:advanced/udp_test/quic_tcpfunc 'not a QUIC function: multisplit'"
check "rejected: payload that never matches"   "rj $T/wrong_payload 'payload: quic_initial never matches tls_client_hello'"
check "rejected: shell and pipe characters"    "rj $T/shell_chars 'unsupported characters' && rj $T/pipe_chars 'unsupported characters'"
check "rejected: drop without a send"          "rj $T/drop 'drop: the packet is dropped'"
check "rejected by the real nfqws2"            "rj $T/engine_payload 'nfqws2: Invalid payload filter' && rj $T/engine_range 'nfqws2: invalid packet range'"
check "rejected: single file source"           "rj tcp_direct/direct_bad 'unknown function: tls_aggressive'"
check "accepted: the good ones"                "for e in $T/good_fake_split $T/good_repo_blob $T/good_hex $T/good_clone $T/mixed_payload catalog-test:advanced/udp_test/quic_good catalog-test:advanced/udp_test/quic_good2 catalog-test:advanced/udp_test/quic_ipfrag_drop tcp_direct/direct_good; do grep -q \"|\$e\$\" $CEXT || exit 1; done"
check "status: 9 TLS, 3 QUIC"                  "$CX status | grep -qx TLS=9 && $CX status | grep -qx QUIC=3"
check "Discord voice: voice*.txt imported as kind voice, a TCP function refused" "grep -q '^voice|fake|--payload=discord_ip_discovery,stun --lua-desync=fake:blob=0x00:repeats=6|catalog-test:advanced/voice_test/voice_good\$' $CEXT && rj catalog-test:advanced/voice_test/voice_tcpfunc 'not a UDP function: multisplit' && $CX status | grep -qx VOICE=1"
check "duplicates (also of the plugin catalog) dropped" "! grep -q 'dup_plugin\|dup_inner' $CEXT $CREJ"
check "http80 and builtin files never imported" "! grep -q 'http_only\|full_preset' $CEXT $CREJ"
check "recommended label first"                "grep '^tls|' $CEXT | head -n 1 | grep -q 'good_fake_split\$'"
check "every strategy starts with --payload"   "! grep -v '^[a-z]*|[^|]*|--payload=' $CEXT"
check "imported blobs renamed ext_*"           "grep -q 'blob=ext_tls_google:' $CEXT && grep -q 'blob=ext_tls_max:' $CEXT && ! grep -q 'blob=tls_google\|blob=tls_max' $CEXT"
check "stock blob file preferred"              "cmp -s $CBL/ext_tls_google.bin /opt/zapret2/files/fake/tls_clienthello_www_google_com.bin"
check "blob downloaded from the source"        "[ -s $CBL/ext_tls_max.bin ] && [ \$(wc -c < $CBL/ext_tls_max.bin) -le 16384 ]"
check "hex blob inlined, clone name kept"      "grep -q 'blob=0x00:badsum' $CEXT && grep -q 'blob=myclone:' $CEXT"
cx_bad=0
while IFS='|' read -r kind tech act origin; do
	case "$kind" in
		tls)  echo "--filter-tcp=443 --filter-l7=tls $act" ;;
		quic) echo "--filter-udp=443 --filter-l7=quic $act" ;;
	esac | sh -c ". $LUCI/comfunc.sh; decl_fix" > /tmp/cx1.txt
	$LUCI/check-opt.sh -t /tmp/cx1.txt > /tmp/cx1.chk 2>&1 || { cx_bad=$((cx_bad + 1)); echo "    REFUSED: $origin"; }
done < $CEXT
check "every offered strategy starts alone with its blobs (nfqws2)" "[ $cx_bad = 0 ]"
$CX status > /tmp/cxs.log
check "status: failures and reasons"           "grep -qx FAILED=2 /tmp/cxs.log && grep -q '^WHY=[0-9]*|unknown function$' /tmp/cxs.log"
T1=$(date -r $CEXT +%s); sleep 1
$CX update > /tmp/cx2.log 2>&1
check "source down: its strategies are kept"   "grep -q \"FAIL .*$FLAKY: .*previous [0-9]* strategies are kept\" /tmp/cx2.log"
check "unchanged catalog not rewritten"        "grep -q 'catalog unchanged' /tmp/cx2.log && [ \$(date -r $CEXT +%s) = $T1 ]"
grep -E 'known from the previous check' /tmp/cx2.log | sed 's/^/    /'
check "nfqws2 results cached: the second update checks nothing again" "grep -q ' known from the previous check, 0 to check' /tmp/cx2.log && rj $T/engine_payload 'nfqws2: Invalid payload filter'"
check "engine cache keyed by the nfqws2 build" "ls /etc/zapret2-luci/catalog-src/engine.* | grep -qE 'engine[.][0-9a-f]{32}$'"
EC=$(ls /etc/zapret2-luci/catalog-src/engine.* | head -n 1)
ZA=$(awk -F'|' -v O="$T/bc_luaexec" '$4 == O { print $1 "|" $3; exit }' $CEXT)
ZACT=$(echo "$ZA" | cut -d'|' -f2)
{ awk -F'|' -v K="$ZA" '!($1 == "ok" && $2 "|" $3 == K)' $EC; echo "rej|$ZA|nfqws2: nfqws2 --dry-run exit code 1"; } > /tmp/ec.new && cp /tmp/ec.new $EC
$CX update > /tmp/cx3.log 2>&1
check "a cached refusal of a z2l_ strategy is checked again" "[ -n '$ZACT' ] && grep -q ' known from the previous check, 1 to check' /tmp/cx3.log && grep -qF -- '$ZACT|' $CEXT"

check "catalogs: a GitHub source whose commit is the one of the last download is not downloaded again, its strategies stay" "grep -qE '^OK +https://github.com/t/catalog-test: unchanged since the last download, [1-9][0-9]* pass the checks' /tmp/cx2.log && grep -q '|$T/good_fake_split\$' $CEXT"
check "catalogs: a source without a commit id (a file, a failing repository) is downloaded as before" "grep -qE '^OK +http://127.0.0.1:8099/lists/tcp_direct.txt: [0-9]+ strategies' /tmp/cx2.log && grep -q 'FAIL .*no-such-repo: the GitHub tree' /tmp/cx2.log"
sed -i 's/|.*/|other/' /etc/zapret2-luci/catalog-src/*.sig
$CX update > /tmp/cx4.log 2>&1
check "catalogs: another plugin or zapret2 build reads an unchanged source again" "grep -qE '^OK +https://github.com/t/catalog-test: [0-9]+ strategies' /tmp/cx4.log"
$CX update force > /tmp/cx4.log 2>&1
check "catalogs: update force downloads an unchanged source" "grep -qE '^OK +https://github.com/t/catalog-test: [0-9]+ strategies' /tmp/cx4.log"
CATALOG_GH_GIT=http://127.0.0.1:9/ghgit $CX update > /tmp/cx4.log 2>&1
sed 's/^/    /' /tmp/cx4.log | grep -E '^    (OK|FAIL)'
check "catalogs: GitHub unreachable - the first GitHub source says so, the others are not tried, the strategies of the last download stay" "grep -q 'FAIL .*catalog-test: GitHub cannot be reached (blocked or no connection) - the previous [0-9]* strategies are kept' /tmp/cx4.log && grep -q 'FAIL .*no-such-repo: GitHub cannot be reached' /tmp/cx4.log && grep -qE '^OK +http://127.0.0.1:8099/lists/tcp_direct.txt' /tmp/cx4.log && grep -q '|$T/good_fake_split\$' $CEXT"

OPT0=$(uci -q get zapret2.config.NFQWS2_OPT)
S1='--payload=tls_client_hello --lua-desync=fake:blob=ext_tls_google:tcp_md5 --lua-desync=multisplit:pos=1,midsld'
$AT render tls "$S1" > /tmp/cx-r1.txt; rc=$?
check "render: blob declared on the first line" "[ $rc = 0 ] && head -n 1 /tmp/cx-r1.txt | grep -q -- '--blob=ext_tls_google:@$CBL/ext_tls_google.bin'"
check "render: result accepted by nfqws2"       "$LUCI/check-opt.sh -t /tmp/cx-r1.txt"

check "render: one profile per line, an empty line between profiles" "[ \$(grep -c -- ' --new\$' /tmp/cx-r1.txt) -ge 1 ] && [ \$(grep -c '^\$' /tmp/cx-r1.txt) -ge \$(grep -c -- ' --new\$' /tmp/cx-r1.txt) ] && ! grep -- '--new' /tmp/cx-r1.txt | grep -vq -- ' --new\$'"

P_OPT=$(uci -q get zapret2.config.NFQWS2_OPT); P_T=$(uci -q get zapret2.config.NFQWS2_PORTS_TCP); P_U=$(uci -q get zapret2.config.NFQWS2_PORTS_UDP)
uci set zapret2.config.NFQWS2_OPT='--filter-tcp=443,8443 --filter-l7=tls --lua-desync=multisplit:pos=1 --new
--filter-udp=443 --filter-l7=quic --lua-desync=fake:blob=fake_default_quic:repeats=6 --new
--filter-udp=50000-50100 --lua-desync=fake:blob=0x00:repeats=6'
uci set zapret2.config.NFQWS2_PORTS_TCP='80,443'
uci set zapret2.config.NFQWS2_PORTS_UDP='443'
uci -q delete zapret2.config.NFQWS2_PORTS_SYNC
uci commit zapret2
$LUCI/sync_config.sh >/dev/null 2>&1
check "ports synced from NFQWS2_OPT (UCI and config)" "[ \"\$(uci -q get zapret2.config.NFQWS2_PORTS_TCP)\" = '443,8443' ] && [ \"\$(uci -q get zapret2.config.NFQWS2_PORTS_UDP)\" = '443,50000-50100' ] && grep -qx 'NFQWS2_PORTS_TCP=\"443,8443\"' /opt/zapret2/config && grep -qx 'NFQWS2_PORTS_UDP=\"443,50000-50100\"' /opt/zapret2/config"
check "keepalive: no profile needs every packet -> 0 (config empty)" "[ \"\$(uci -q get zapret2.config.NFQWS2_PORTS_TCP_KEEPALIVE)\" = 0 ] && [ \"\$(uci -q get zapret2.config.NFQWS2_PORTS_UDP_KEEPALIVE)\" = 0 ] && grep -qE '^NFQWS2_PORTS_TCP_KEEPALIVE=(\"\")?$' /opt/zapret2/config"
uci set zapret2.config.NFQWS2_OPT='--filter-tcp=80 --filter-l7=http --payload=http_req --lua-desync=multisplit:pos=method+2 --new
--filter-tcp=443 --filter-l7=tls --lua-desync=multisplit:pos=1 --new
--filter-udp=50000-50100 --out-range=-n30 --lua-desync=fake:blob=0x00:repeats=2 --new
--filter-udp=443 --filter-l7=quic --out-range=-n3 --lua-desync=fake:blob=fake_default_quic:repeats=6 --new
--lua-desync=multisplit:pos=2'
uci commit zapret2
$LUCI/sync_config.sh >/dev/null 2>&1
A_UPO=$(uci -q get zapret2.config.NFQWS2_UDP_PKT_OUT); A_UKA=$(uci -q get zapret2.config.NFQWS2_PORTS_UDP_KEEPALIVE)
uci set zapret2.config.NFQWS2_MANUAL=NFQWS2_UDP_PKT_OUT; uci set zapret2.config.NFQWS2_UDP_PKT_OUT=5; uci commit zapret2
$LUCI/sync_config.sh >/dev/null 2>&1
check "automatic packet counts: a profile that names packet 30 raises NFQWS2_UDP_PKT_OUT to 30 (no every-packet port needed); set by hand it stays 5" "[ '$A_UPO' = 30 ] && [ '$A_UKA' = 0 ] && [ \"\$(uci -q get zapret2.config.NFQWS2_UDP_PKT_OUT)\" = 5 ] && grep -qx 'NFQWS2_UDP_PKT_OUT=\"5\"' /opt/zapret2/config"
check "keepalive: HTTP requests on 80, UDP out-range past the limit; 443/quic within it and the unfiltered one not" "[ \"\$(uci -q get zapret2.config.NFQWS2_PORTS_TCP_KEEPALIVE)\" = 80 ] && [ \"\$(uci -q get zapret2.config.NFQWS2_PORTS_UDP_KEEPALIVE)\" = 50000-50100 ] && grep -qx 'NFQWS2_PORTS_TCP_KEEPALIVE=\"80\"' /opt/zapret2/config && grep -qx 'NFQWS2_PORTS_UDP_KEEPALIVE=\"50000-50100\"' /opt/zapret2/config"
P_UPO=$(uci -q get zapret2.config.NFQWS2_UDP_PKT_OUT); uci set zapret2.config.NFQWS2_UDP_PKT_OUT=40; uci commit zapret2
$LUCI/sync_config.sh >/dev/null 2>&1
check "keepalive: the limit is NFQWS2_UDP_PKT_OUT (-n30 within 40 -> 0)" "[ \"\$(uci -q get zapret2.config.NFQWS2_PORTS_UDP_KEEPALIVE)\" = 0 ]"
uci set zapret2.config.NFQWS2_UDP_PKT_OUT="${P_UPO:-5}"; uci commit zapret2
uci set zapret2.config.NFQWS2_MANUAL=none; uci commit zapret2; $LUCI/sync_config.sh >/dev/null 2>&1
PK() { printf '%s\n' "$1" | sh -c ". $LUCI/comfunc.sh; pkt_from_opt $2"; }
check "automatic packet counts: 20 3 5 3; the automatic host list or an --in-range = 10 incoming TCP; -d<N> counts the handshake; a range past 200 or without an end changes nothing" "[ \"\$(PK '--filter-tcp=443 --lua-desync=multisplit:pos=1' 0)\" = '20 3 5 3' ] && [ \"\$(PK '--filter-tcp=443 --lua-desync=multisplit:pos=1' 1)\" = '20 10 5 3' ] && [ \"\$(PK '--filter-tcp=443 --in-range=-s5556 --out-range=-d40 --lua-desync=wssize:wsize=1:scale=6 --new --filter-udp=443 --out-range=-n300 --in-range=-n7 --lua-desync=fake:blob=0x00' 0)\" = '43 10 5 7' ] && [ \"\$(PK '--filter-tcp=443 --out-range=s1- --in-range=x --lua-desync=multisplit:pos=1' 0)\" = '20 3 5 3' ]"
printf '%s\n' 'table inet zapret2 {' '  meta mark set mark or 0x40000000' '}' 'table inet other {' '  meta mark set mark and 0xbfffffff xor 0x40000000' '  ct mark set 0x00100000' '}' > /tmp/mk-nft.txt
MK() { MARKS_NFT="$1" MARKS_IPRULE="$2" sh -c ". $LUCI/comfunc.sh; marks_free"; }
printf '%s\n' 'table inet other {' 'meta mark set meta mark | 0x40000000' '}' >/tmp/mark233
check "symbolic nft OR reserves a used bit" "[ \"\$(MK 'cat /tmp/mark233' true)\" = '0x80000000 0x20000000' ]"
check "automatic marks: the stock ones while nothing else sets them (zapret2's own table and a mask do not count); a table of other software that sets 0x40000000 -> another free bit; a routing rule on 0x20000000 -> the second mark moves" "[ \"\$(MK true true)\" = '0x40000000 0x20000000' ] && [ \"\$(MK 'head -n 3 /tmp/mk-nft.txt' true)\" = '0x40000000 0x20000000' ] && [ \"\$(MK 'cat /tmp/mk-nft.txt' true)\" = '0x80000000 0x20000000' ] && [ \"\$(MK true 'echo 100: from all fwmark 0x20000000/0x20000000 lookup 100')\" = '0x40000000 0x10000000' ]"
uci set zapret2.config.DESYNC_MARK=0x10000000; uci set zapret2.config.NFQWS2_TCP_PKT_IN=7; uci -q delete zapret2.config.NFQWS2_MANUAL; uci commit zapret2
$LUCI/renew-cfg.sh >/dev/null 2>&1; A_MAN=$(uci -q get zapret2.config.NFQWS2_MANUAL)
$LUCI/sync_config.sh >/dev/null 2>&1
check "an upgrade keeps what differs from the automatic value as set by hand ($A_MAN), a sync does not touch it; taken out of the list it is automatic again" "[ '$A_MAN' = 'NFQWS2_TCP_PKT_IN DESYNC_MARK' ] && [ \"\$(uci -q get zapret2.config.DESYNC_MARK)\" = 0x10000000 ] && grep -qx 'NFQWS2_TCP_PKT_IN=\"7\"' /opt/zapret2/config && uci set zapret2.config.NFQWS2_MANUAL=none && uci commit zapret2 && $LUCI/sync_config.sh >/dev/null 2>&1 && [ \"\$(uci -q get zapret2.config.DESYNC_MARK)\" = 0x40000000 ] && [ \"\$(uci -q get zapret2.config.NFQWS2_TCP_PKT_IN)\" = \"\$( [ \"\$(uci -q get zapret2.config.MODE_FILTER)\" = autohostlist ] && echo 10 || echo 3 )\" ] && grep -qx 'DESYNC_MARK=0x40000000' /opt/zapret2/config"
uci set zapret2.config.NFQWS2_OPT='--filter-l7=tls --lua-desync=multisplit:pos=1'
uci set zapret2.config.NFQWS2_PORTS_TCP='80,443'
uci commit zapret2
$LUCI/sync_config.sh >/dev/null 2>&1
check "a profile without port filter leaves the ports alone" "[ \"\$(uci -q get zapret2.config.NFQWS2_PORTS_TCP)\" = '80,443' ]"
uci set zapret2.config.NFQWS2_OPT='--filter-tcp=443 --lua-desync=multisplit:pos=1'
uci set zapret2.config.NFQWS2_PORTS_SYNC=0; uci set zapret2.config.NFQWS2_PORTS_TCP_KEEPALIVE=8080
uci commit zapret2
$LUCI/sync_config.sh >/dev/null 2>&1
check "sync off: ports untouched" "[ \"\$(uci -q get zapret2.config.NFQWS2_PORTS_TCP)\" = '80,443' ] && [ \"\$(uci -q get zapret2.config.NFQWS2_PORTS_TCP_KEEPALIVE)\" = 8080 ]"
uci set zapret2.config.NFQWS2_OPT="$P_OPT"; uci set zapret2.config.NFQWS2_PORTS_TCP="$P_T"; uci set zapret2.config.NFQWS2_PORTS_UDP="$P_U"
uci -q delete zapret2.config.NFQWS2_PORTS_SYNC; uci commit zapret2
$LUCI/sync_config.sh >/dev/null 2>&1
uci set zapret2.config.NFQWS2_OPT="$(cat /tmp/cx-r1.txt)"
$AT render tls "$S1" > /tmp/cx-r2.txt
check "render again: still one declaration"     "[ \$(grep -o -- '--blob=ext_tls_google:' /tmp/cx-r2.txt | wc -l) = 1 ]"
uci set zapret2.config.NFQWS2_OPT="$(cat /tmp/cx-r2.txt)"
$AT render tls '--payload=tls_client_hello --lua-desync=multisplit:pos=2' > /tmp/cx-r3.txt
check "render without ext blob: declaration dropped" "! grep -q -- '--blob=ext_' /tmp/cx-r3.txt"
uci set zapret2.config.NFQWS2_OPT="$(cat /tmp/cx-r2.txt)"
uci -q delete zapret2.config.CATALOG_SRC
uci add_list zapret2.config.CATALOG_SRC=http://127.0.0.1:8099/lists/tcp_direct.txt
uci commit zapret2
mkdir -p /etc/zapret2-luci/history; echo 'NFQWS2_OPT="--lua-desync=fake:blob=ext_tls_max"' > /etc/zapret2-luci/history/1.conf
$CX update > /tmp/cx3.log 2>&1
check "removed sources forgotten"               "! grep -q catalog-test $CEXT && grep -q direct_good $CEXT"
check "blob of a previous config kept"          "[ -f $CBL/ext_tls_max.bin ]"
rm -f /etc/zapret2-luci/history/1.conf
$CX update > /tmp/cx3b.log 2>&1
check "unused blob removed, blob of the config kept" "[ ! -f $CBL/ext_tls_max.bin ] && [ -f $CBL/ext_tls_google.bin ]"
uci set zapret2.config.NFQWS2_OPT="$OPT0"; uci commit zapret2

SF1="--lua-init=fake_default_tls=tls_mod(fake_default_tls,'rnd') --payload=tls_client_hello --lua-desync=tcpseg:pos=0,-1:seqovl=#fake_default_tls:seqovl_pattern=fake_default_tls --lua-desync=drop"
SF2="--payload=tls_client_hello --lua-desync=luaexec:code=desync.patmod=tls_mod(fake_default_tls,'rnd,dupsid,padencap',desync.reasm_data) --lua-desync=multisplit:pos=10:seqovl=#patmod:seqovl_pattern=patmod"
X1='--payload=tls_client_hello --lua-desync=z2l_tls_mod:blob=fake_default_tls:mods=rnd:to=z2l_fake_default_tls_rnd --lua-desync=tcpseg:pos=0,-1:seqovl=#z2l_fake_default_tls_rnd:seqovl_pattern=z2l_fake_default_tls_rnd --lua-desync=drop'
X2='--payload=tls_client_hello --lua-desync=z2l_tls_mod:blob=fake_default_tls:mods=rnd,dupsid,padencap:to=patmod:reasm --lua-desync=multisplit:pos=10:seqovl=#patmod:seqovl_pattern=patmod'
printf '%s\n' "$SF1" "$SF2" '--lua-desync=luaexec:code=os.exit' '--lua-init=@/tmp/evil.lua --lua-desync=multisplit:pos=2' > /tmp/sf.in
printf '%s\n' "$X1" "$X2" '--lua-desync=luaexec:code=os.exit' '--lua-init=@/tmp/evil.lua --lua-desync=multisplit:pos=2' > /tmp/sf.want
sh -c ". $LUCI/comfunc.sh; strat_fix" < /tmp/sf.in > /tmp/sf.out
diff /tmp/sf.want /tmp/sf.out | sed 's/^/    /'
check "strat_fix: blockcheck2 Lua code -> z2l_tls_mod, any other code left alone" "cmp -s /tmp/sf.out /tmp/sf.want"
printf 'a|b|%s\n' "$SF2" 'x|--lua-desync=luaexec:code=desync.patmod=tls_mod(fake_default_tls,QQ)' > /tmp/sf2.in
sh -c ". $LUCI/comfunc.sh; strat_fix 2" < /tmp/sf2.in > /tmp/sf2.out
check "strat_fix <n>: the first n fields kept, a shorter line untouched" "[ \"\$(head -n 1 /tmp/sf2.out)\" = 'a|b|$X2' ] && [ \"\$(tail -n 1 /tmp/sf2.out)\" = \"\$(tail -n 1 /tmp/sf2.in)\" ]"
BCL=$(ls -t /usr/share/zapret2-luci/bc-list.*.gz | head -n 1)
gunzip -c $BCL | cut -d'|' -f2- | sh -c ". $LUCI/comfunc.sh; strat_fix" > /tmp/sf.bc
check "every blockcheck2 strategy fits the strategy charset after strat_fix (none skipped)" "[ -s /tmp/sf.bc ] && ! grep -v '^--[A-Za-z0-9 _.,:=+/<>@%#~!-]*\$' /tmp/sf.bc"
gunzip -c $BCL | grep 'tls_mod(' | cut -d'|' -f2- | sh -c ". $LUCI/comfunc.sh; strat_fix" |
	awk '{ printf "%s--filter-tcp=443 --filter-l7=tls %s\n", (NR > 1 ? "--new " : ""), $0 }' | sh -c ". $LUCI/comfunc.sh; decl_fix" > /tmp/sf.opt
check "the 15 rewritten blockcheck2 strategies start in one nfqws2, plugin Lua declared once" "[ \$(grep -c 'z2l_tls_mod' /tmp/sf.opt) = 15 ] && [ \$(grep -o -- '--lua-init=@/etc/zapret2-luci/lua/z2l.lua' /tmp/sf.opt | wc -l) = 1 ] && cmp -s /usr/share/zapret2-luci/z2l.lua /etc/zapret2-luci/lua/z2l.lua && $LUCI/check-opt.sh -t /tmp/sf.opt > /tmp/sf.chk 2>&1"
$AT render tls "$SF2" > /tmp/sf-r.txt; rc=$?
check "render (Apply): a blockcheck2 strategy with Lua code is rewritten and accepted" "[ $rc = 0 ] && grep -q 'z2l_tls_mod:blob=fake_default_tls:mods=rnd,dupsid,padencap:to=patmod:reasm' /tmp/sf-r.txt && head -n 1 /tmp/sf-r.txt | grep -q -- '--lua-init=@/etc/zapret2-luci/lua/z2l.lua' && $LUCI/check-opt.sh -t /tmp/sf-r.txt > /tmp/sf-r.chk 2>&1"
rm -rf /etc/zapret2-luci/lua
( umask 077; sh -c ". $LUCI/comfunc.sh; decl_fix" < /tmp/sf.opt > /tmp/sf77.opt )
P77=$(ls -l /etc/zapret2-luci/lua/z2l.lua | cut -c1-10)
chmod 600 /etc/zapret2-luci/lua/z2l.lua; chmod 700 /etc/zapret2-luci/lua
( umask 077; sh -c ". $LUCI/comfunc.sh; decl_fix" < /tmp/sf.opt > /dev/null )
check "umask 077: the plugin Lua stays readable for the unprivileged nfqws2 (made and repaired)" "[ '$P77' = '-rw-r--r--' ] && [ \"\$(ls -l /etc/zapret2-luci/lua/z2l.lua | cut -c1-10)\" = '-rw-r--r--' ] && $LUCI/check-opt.sh -t /tmp/sf77.opt > /tmp/sf77.chk 2>&1"
printf '%s\n' '--filter-tcp=443 --filter-l7=tls --payload=tls_client_hello --lua-desync=fake:blob=tls_google:repeats=2 --lua-desync=multisplit:pos=1' | sh -c ". $LUCI/comfunc.sh; decl_fix" > /tmp/bl1.opt
sed 's/fake:blob=tls_google:repeats=2 --lua-desync=//' /tmp/bl1.opt | sh -c ". $LUCI/comfunc.sh; decl_fix" > /tmp/bl2.opt
head -n 1 /tmp/bl1.opt | cut -c1-150 | sed 's/^/    /'
check "a blob a strategy names without a declaration is taken from the blobs of the other projects (ext_<name>), nfqws2 accepts it; no longer used = the declaration goes" "head -n 1 /tmp/bl1.opt | grep -qE -- '^--blob=tls_google:@/[a-z/0-9-]*/blobs/ext_tls_google[.]bin\$' && $LUCI/check-opt.sh -t /tmp/bl1.opt > /tmp/bl1.chk 2>&1 && ! grep -q -- '--blob=tls_google' /tmp/bl2.opt"
printf '%s\n' '--blob=myown:0x0102 --blob=ext_gone:@/etc/zapret2-luci/blobs/ext_gone.bin --blob=quic_initial_vk_com:@/opt/zapret2/files/fake/quic_initial_vk_com.bin --lua-init=@/etc/zapret2-luci/lua/z2l.lua' \
	'--filter-udp=443 --filter-l7=quic --lua-desync=fake:blob=quic_initial_www_google_com:repeats=2' > /tmp/df.in
sh -c ". $LUCI/comfunc.sh; decl_fix" < /tmp/df.in > /tmp/df.out
sed 's/^/    /' /tmp/df.out
check "decl_fix: stock file blob declared, unused ones it manages dropped, own one kept" "head -n 1 /tmp/df.out | grep -qx -- '--blob=quic_initial_www_google_com:@/opt/zapret2/files/fake/quic_initial_www_google_com.bin' && grep -q -- '--blob=myown:0x0102' /tmp/df.out && ! grep -q 'ext_gone\|quic_initial_vk_com\|z2l' /tmp/df.out"
sh -c ". $LUCI/comfunc.sh; decl_fix" < /tmp/df.out > /tmp/df.out2
check "decl_fix: a second run changes nothing" "cmp -s /tmp/df.out /tmp/df.out2"
OPTK=$(uci -q get zapret2.config.NFQWS2_OPT)
uci set zapret2.config.NFQWS2_OPT='--filter-tcp=443 --filter-l7=tls --lua-desync=multisplit:pos=2 --new
--filter-udp=443 --filter-l7=quic --lua-desync=fake:blob=quic_initial_www_google_com:repeats=2'
uci commit zapret2
$LUCI/safe-apply.sh apply 0 sync > /tmp/sa-decl.log 2>&1; rc=$?
sed 's/^/    /' /tmp/sa-decl.log
check "safe-apply: a missing blob declaration added to UCI and the config" "[ $rc = 0 ] && grep -q 'declarations brought in line' /tmp/sa-decl.log && uci -q get zapret2.config.NFQWS2_OPT | grep -q -- '--blob=quic_initial_www_google_com:@' && grep -q -- '--blob=quic_initial_www_google_com:@' /opt/zapret2/config"
$LUCI/safe-apply.sh apply 0 sync > /tmp/sa-decl2.log 2>&1
check "safe-apply: nothing to change the second time" "! grep -q 'declarations brought in line' /tmp/sa-decl2.log"
uci set zapret2.config.NFQWS2_OPT="$OPTK"; uci commit zapret2
$LUCI/safe-apply.sh apply 0 sync >/dev/null 2>&1
check "final checks: 5 strategies by default, 3 for a stuck domain" "grep -q 'CONFIRM=\${AUTOTUNE_CONFIRM:-5}' $AT && grep -q 'STUCK_N=\${AUTOTUNE_STUCK:-3}' $AT"
check "final checks per profile: tls:2,p4:7 = 2 for tls, 7 for p4, 5 for the others; a bare number for all" "[ \"\$(AUTOTUNE_TEST=1 AUTOTUNE_CONFIRM=tls:2,p4:7 $AT _conf tls google quic p4 p40)\" = '2 5 5 7 5 ' ] && [ \"\$(AUTOTUNE_TEST=1 AUTOTUNE_CONFIRM=10 $AT _conf tls p4)\" = '10 10 ' ] && ! $AT _conf tls >/dev/null 2>&1"

uci -q delete zapret2.config.CATALOG_SRC
uci add_list zapret2.config.CATALOG_SRC=https://github.com/t/catalog-test
uci commit zapret2
$CX update > /dev/null 2>&1
cp /etc/hosts /tmp/hosts.saved
echo "$STUB_IP at1.test at2.test" >> /etc/hosts
cp $GL /tmp/google.saved 2>/dev/null
printf '%s\n' youtube.com googlevideo.com > $GL
SUMA=$(cfgsum)
AUTOTUNE_CURL_OPT=-k $AT start tls at1.test - - force 1 60 6 catalog-ext > /tmp/at-x.log 2>&1; rc=$?
check "autotune from the downloaded catalog started" "[ $rc = 0 ]"
i=0; while ! $AT status | grep -q 'state: finished' && [ $i -lt 180 ]; do sleep 2; i=$((i+1)); done
cp /tmp/hosts.saved /etc/hosts
cp /tmp/google.saved $GL 2>/dev/null || : > $GL
cut -c1-160 /tmp/zapret2.d/autotune.res | sed 's/^/    /'
check "autotune finished"                       "$AT status | grep -q 'state: finished'"
check "only downloaded strategies (+ current, baseline)" "! grep -q '|catalog|' /tmp/zapret2.d/autotune.res && grep -q '|catalog-test:advanced/tcp_test/good_repo_blob|' /tmp/zapret2.d/autotune.res"
check "candidate with an imported blob measured, not rejected" "! grep -q 'rejected by nfqws2' /tmp/zapret2.d/autotune.log && grep -q '^tls|\\([1-9][0-9]*\\)|\\1|[0-9]*|catalog-test:advanced/tcp_test/good_repo_blob|.*blob=ext_tls_max' /tmp/zapret2.d/autotune.res"
check "live config never changed"               "[ \"\$(cfgsum)\" = \"$SUMA\" ]"

check "set: unknown source refused"          "! $CX set 0 '30 4 * * 1' z2k no-such-source"
check "set: bad schedule refused"            "! $CX set 0 '* * * * *; reboot' z2k && ! grep -q reboot /etc/crontabs/root"
mkdir -p /etc/zapret2-luci/catalog-user
printf '%s\n' '--payload=tls_client_hello --lua-desync=multisplit:pos=7,midsld' '# a note' '--payload=tls_client_hello --lua-desync=fake:blob=no_such_blob' > /etc/zapret2-luci/catalog-user/tcp-mine.txt
printf '%s\n' '--payload=quic_initial --lua-desync=fake:blob=fake_default_quic:repeats=13' > /etc/zapret2-luci/catalog-user/udp-mine.txt
$CX set 0 '30 4 * * 1' flowseal kinlay > /dev/null
$CX update > /tmp/cx7.log 2>&1; rc=$?
sed 's/^/    /' /tmp/cx7.log | grep -E '^    (OK|FAIL|TLS)'
check "flowseal: nfqws2 configs read - every profile of NFQWS_ARGS_CUSTOM a strategy, the blobs named in nfqws2.conf taken from the repository" "[ $rc = 0 ] && grep -qE '^OK +flowseal: [0-9]+ strategies, [1-9][0-9]* pass the checks, [0-9]+ rejected, [1-9]' /tmp/cx7.log && grep -q '|flowseal:[a-z]*#p[0-9]*\$' $CEXT && grep -q 'blob=ext_' $CEXT"
check "kinlay: winws2 .bat presets read (lines joined, quotes and %variables% dropped), the blobs named in lua/blobs.lua" "grep -qE '^OK +kinlay: [0-9]+ strategies, [1-9][0-9]* pass the checks, [0-9]+ rejected, [1-9]' /tmp/cx7.log && grep -q '|kinlay:general__[A-Z0-9]*_#p[0-9]*\$' $CEXT && ! cut -d'|' -f3 $CEXT | grep -q '%\|\"\|\^'"
check "own lists: every .txt of /etc/zapret2-luci/catalog-user is the source 'user' (tcp* = TLS, udp* = QUIC), a strategy with an unknown blob rejected" "grep -qE '^OK +user: 3 strategies, 2 pass' /tmp/cx7.log && grep -q '^tls|.*|user:tcp-mine/1\$' $CEXT && grep -q '^quic|.*|user:udp-mine/1\$' $CEXT && grep -q '^user:tcp-mine/3|' $CREJ && ! $CX sources | grep -q '^user|'"
rm -rf /etc/zapret2-luci/catalog-user
$CX set 0 '30 4 * * 1' zemidala > /dev/null
$CX update > /tmp/cx8.log 2>&1
sed 's/^/    /' /tmp/cx8.log | grep -E '^    (OK|FAIL|TLS)'
check "zemidala: strategies by provider read from data/AS<n>.json - the steps joined, the payload of the protocol put first, a step with shell text and an unknown protocol skipped, a pending file not read; off by default" "grep -qE '^OK +zemidala: 3 strategies, 2 pass' /tmp/cx8.log && grep -q '^tls|.*|--payload=tls_client_hello --lua-desync=multisplit:pos=3,midsld|zemidala:AS64500/1\$' $CEXT && grep -q '^quic|.*|zemidala:AS64500/3\$' $CEXT && grep -q '^zemidala:AS64500/2|' $CREJ && ! grep -q 'reboot\|pending\|http_hostcase' $CEXT $CREJ && $CX sources | grep -q '^zemidala|.*|1\$'"
$CX set 0 '30 4 * * 1' https://github.com/zemidala/nfqws2-strategies > /dev/null
$CX update > /tmp/cx8.log 2>&1
check "zemidala: a GitHub link to a repository of that layout is read the same way" "grep -qE '^OK +https://github.com/zemidala/nfqws2-strategies: 3 strategies, 2 pass' /tmp/cx8.log && grep -q '|nfqws2-strategies:data/AS64500/1\$' $CEXT"
$CX set 0 '30 4 * * 1' https://github.com/t/auto-test https://github.com/klaymm/nfqws2-router https://github.com/kinlay0/zapret2-discord-youtube-strats > /dev/null
$CX update > /tmp/cx9.log 2>&1
sed 's/^/    /' /tmp/cx9.log | grep -E '^    (OK|FAIL|TLS)'
check "any repository: the files that can hold strategies are found by themselves and read by their content - JSON (a list of strategies, a command in a value, the protocol named next to it)" "grep -q '^tls|.*|--payload=tls_client_hello --lua-desync=multisplit:pos=11,midsld|auto-test:presets/pack/1\$' $CEXT && grep -q '^tls|.*pos=11,midsld|auto-test:presets/pack/2\$' $CEXT && grep -q '^quic|.*repeats=15|auto-test:presets/pack/3\$' $CEXT"
check "any repository: a Windows start file - the lines joined over empty ones, quotes and %variables% dropped, a quoted value with a space kept whole, every profile a strategy, its blob taken from the repository" "grep -q '^tls|.*|--payload=tls_client_hello --lua-desync=fake:blob=ext_mine:repeats=3 --lua-desync=multisplit:pos=12|auto-test:start/3#p1\$' $CEXT && grep -q '^quic|.*repeats=16|auto-test:start/3#p2\$' $CEXT && [ -s $CBL/ext_mine.bin ]"
check "any repository: a config with a quoted value over several lines, a note inside it skipped; a commented example, a value with shell text, a host list and the README not offered" "grep -q '^tls|.*|--payload=tls_client_hello --lua-desync=multisplit:pos=13,midsld|auto-test:router/ARGS_MAIN\$' $CEXT && ! grep -q 'pos=99\|pos=14\|pos=98\|pos=97\|reboot' $CEXT $CREJ"
check "any repository: two registry sources read by their links alone give what their own settings give" "grep -qE '^OK +https://github.com/klaymm/nfqws2-router: [0-9]+ strategies, [1-9][0-9]* pass the checks, [0-9]+ rejected, [1-9]' /tmp/cx9.log && grep -qE '^OK +https://github.com/kinlay0/zapret2-discord-youtube-strats: [0-9]+ strategies, [1-9][0-9]* pass the checks, [0-9]+ rejected, [1-9]' /tmp/cx9.log && grep -q '|nfqws2-router:strategies/alt/NFQWS_ARGS_CUSTOM#p[0-9]*\$' $CEXT && grep -q '|zapret2-discord-youtube-strats:general__ALT14_/[0-9]*#p[0-9]*\$' $CEXT"
$CX set 0 '30 4 * * 1' z2k keenetic blockcheckw youtubediscord > /dev/null
$CX update > /tmp/cx5.log 2>&1; rc=$?
sed 's/^/    /' /tmp/cx5.log | grep -E '^    (OK|FAIL|TLS)'
check "four upstream sources updated"        "[ $rc = 0 ] && [ \$(grep -c '^OK ' /tmp/cx5.log) = 4 ]"
check "z2k: circular split, strategy 1 kept with its blob" "grep -q 'blob=ext_tls_clienthello_max_ru:repeats=6 .*multisplit.*|z2k:strats_new2/manual_autocircular_rkn#1\$' $CEXT"
check "z2k: blob name resolved through the init script variables" "[ -s $CBL/ext_tls_clienthello_max_ru.bin ] && grep -q 'blob=ext_quic5:repeats=3|z2k:quic_strats/quic_autocircular#1\$' $CEXT"
check "z2k: strategy= and final dropped, clone kept" "grep -q 'z2k_real_ya_ru.*|z2k:strats_new2/manual_autocircular_rkn#4\$' $CEXT && ! grep -q 'strategy=\|:final' $CEXT"
check "z2k: own Lua functions and range syntax rejected" "rj z2k:strats_new2/manual_autocircular_rkn#2 'unknown function: z2k_tls_magic' && rj z2k:strats_new2/manual_autocircular_rkn#3 'not a number: repeats=2-6' && rj z2k:quic_strats/quic_autocircular#2 'unknown function: z2k_quic_morph_v2'"
check "z2k: the port 80 profile skipped, the Discord voice one offered as kind voice" "! grep -q 'manual_autocircular_http' $CEXT $CREJ && grep -q '^voice|fake|.*|z2k:quic_strats/discord_voice#1\$' $CEXT"
check "keenetic: 3 TLS sub-strategies + QUIC"  "[ \$(grep -c '|keenetic:nfqws2/NFQWS_ARGS#[123]\$' $CEXT) = 3 ] && grep -q 'blob=ext_quic_initial:repeats=11|keenetic:nfqws2/NFQWS_ARGS_QUIC\$' $CEXT"
check "keenetic: instances outside the rotation ignored" "! grep -q http_methodeol $CEXT $CREJ"
check "blockcheckw: lines read, --lua-init and luaexec rejected" "grep -q '|blockcheckw:tls13/1\$' $CEXT && rj blockcheckw:tls13/2 'not a strategy option: --lua-init' && rj blockcheckw:tls13/4 'luaexec'"
check "youtubediscord: archived copy read from the package" "grep -qE '^OK +youtubediscord: [0-9]{4} strategies' /tmp/cx5.log && [ \$(grep -c '|youtubediscord:' $CEXT) -gt 300 ]"
check "youtubediscord: INI blob declared only in a preset (file name with spaces)" "grep -q 'blob=ext_tls_google:ip_autottl=-1,3-20:ip6_autottl=-1,3-20:repeats=6:tcp_ack=-66000|youtubediscord:tcp/censorliber_tls_google_syndata_tcpack_fake\$' $CEXT"
check "youtubediscord: preset profiles taken apart, templates skipped" "grep -q '|youtubediscord:general_ALT__game_filter_#p[0-9]*\$' $CEXT && ! grep -q '_TEMPLATE\|_HOWTO' $CEXT $CREJ"
check "no profile option leaked into a strategy" "! cut -d'|' -f3 $CEXT | grep -q -- '--filter\|--hostlist\|--ipset\|--wf-\|--lua-init\|--blob'"
check "--payload not repeated before the first action" "! grep -q -- '--payload=quic_initial --out-range=-n8 --payload=quic_initial' $CEXT"
check "sources: defaults enabled"            "uci -q delete zapret2.config.CATALOG_SRC && [ \"\$($CX sources | awk -F'|' '\$5 == 1 { print \$1 }' | tr '\n' ' ')\" = 'z2k keenetic blockcheckw flowseal kinlay youtubediscord ' ]"

SNAP=/usr/share/zapret2-luci/catalog-ext.txt.gz
check "snapshot shipped"                     "[ -s $SNAP ] && zcat $SNAP | head -n 1 | grep -q '^# snapshot ' && [ \$(zcat $SNAP | grep -c '^tls|') -gt 100 ] && [ \$(zcat $SNAP | grep -c '^quic|') -gt 10 ]"
check "every snapshot blob is shipped"       "for b in \$(zcat $SNAP | grep -oE '(blob|pattern|seqovl_pattern|fallback)=ext_[A-Za-z0-9_]*' | sed 's/^[a-z_]*=//' | sort -u); do [ -s /usr/share/zapret2-luci/blobs/\$b.bin ] || exit 1; done"
mv $CEXT /tmp/cext.saved
check "without a download the snapshot is in use" "$CX status | grep -qx IN_USE=snapshot"
SB=$(zcat $SNAP | grep -m 1 '^tls|.*blob=ext_' | cut -d'|' -f3)
SBN=$(echo "$SB" | grep -oE '(blob|pattern|seqovl_pattern|fallback)=ext_[A-Za-z0-9_]*' | head -n 1 | sed 's/^[a-z_]*=//')
rm -f $CBL/$SBN.bin
$AT render tls "$SB" > /tmp/cx-r4.txt
check "render of a snapshot strategy: blob copied to /etc, declared there" "head -n 1 /tmp/cx-r4.txt | grep -q -- '--blob=$SBN:@$CBL/$SBN.bin' && cmp -s $CBL/$SBN.bin /usr/share/zapret2-luci/blobs/$SBN.bin"
check "render result accepted by nfqws2"     "$LUCI/check-opt.sh -t /tmp/cx-r4.txt"
AUTOTUNE_PROBE=/tmp/at-probe2.sh $AT start tls blk.test - - quick 1 60 1 catalog - fast >/dev/null 2>&1
i=0; while ! $AT status | grep -q 'state: finished' && [ $i -lt 240 ]; do sleep 2; i=$((i+1)); done
echo "    quick from the plugin catalog + snapshot: $(grep -c '^tls|' /tmp/zapret2.d/autotune.res) candidates"
check "catalog = plugin catalog + snapshot, quick keeps it short" "grep -q '|catalog|' /tmp/zapret2.d/autotune.res && grep -v '|catalog|\||baseline|\||current|' /tmp/zapret2.d/autotune.res | grep -q '^tls|' && [ \$(grep -c '^tls|' /tmp/zapret2.d/autotune.res) -lt 150 ]"
mv $SNAP /tmp/snap.saved
check "catalog-ext refused with neither download nor snapshot" "$AT start tls at1.test - - quick 1 60 2 catalog-ext | grep -q 'no downloaded catalog'"
mv /tmp/snap.saved $SNAP; mv /tmp/cext.saved $CEXT

uci set zapret2.config.CATALOG_ENABLE=1
uci set zapret2.config.CATALOG_SCHEDULE='30 4 * * 1'
uci commit zapret2
$LUCI/sync_config.sh >/dev/null 2>&1
check "catalog cron task added"                 "grep -q '^30 4 \* \* 1 /usr/libexec/zapret2-luci/catalog.sh update .*# zapret2-luci-catalogs' /etc/crontabs/root"
uci set zapret2.config.CATALOG_CRONTAB='* * * * *; reboot'
uci commit zapret2
$LUCI/sync_config.sh >/dev/null 2>&1
check "bad catalog cron expression falls back"  "grep -q '^30 4 \* \* 1 /usr/libexec/zapret2-luci/catalog.sh' /etc/crontabs/root && ! grep -q reboot /etc/crontabs/root"
uci set zapret2.config.CATALOG_ENABLE=0; uci -q delete zapret2.config.CATALOG_CRONTAB; uci commit zapret2
$LUCI/sync_config.sh >/dev/null 2>&1
check "catalog cron task removed"               "! grep -q zapret2-luci-catalogs /etc/crontabs/root"
uci -q delete zapret2.config.CATALOG_SRC; uci commit zapret2
unset CATALOG_GH_API CATALOG_GH_RAW CATALOG_GH_GIT
ps w > /tmp/ps.txt
grep -E 'nfqws2 .*(--dry-run|--intercept=0|--qnum=4[12][0-9][0-9][0-9])' /tmp/ps.txt | grep -v grep | sed 's/^/    LEFT: /' | cut -c1-160
check "no check-opt or test nfqws2 left running (check-opt, autotune, catalog update)" "! grep -E 'nfqws2 .*(--dry-run|--intercept=0|--qnum=4[12][0-9][0-9][0-9])' /tmp/ps.txt | grep -vq grep"

mv /tmp/zapret2.initd.saved /etc/init.d/zapret2 2>/dev/null

sed -i 's/^LAST=.*/LAST=2000-01-01 00:00:00/' /etc/zapret2-luci/catalog-ext.state
$CX install-snapshot > /tmp/cx3.log 2>&1
check "install: the package snapshot replaces an older download" "grep -q 'replaced by the package snapshot' /tmp/cx3.log && [ ! -f /etc/zapret2-luci/catalog-ext.txt ] && $CX status | grep -q 'IN_USE=snapshot'"
check "the update logs have no noise of the shell (Broken pipe)" "[ -s /tmp/cx1.log ] && [ -s /tmp/cx5.log ] && ! grep -qi 'broken pipe' /tmp/cx1.log /tmp/cx2.log /tmp/cx3.log /tmp/cx5.log"
}

sec_25()
{
check "use the bundled core for section 25" "use_bundled_core"
echo
echo "================ [t+$(( $(date +%s) - T0 ))s] 25. health check, scheduled check, devices, voice presets ================"
fx_env; fx_at
export DIAG_DNS_DOMAINS=at1.test DIAG_HEALTH_SITES=at1.test
[ -f /etc/config/firewall ] || printf 'config defaults\n' > /etc/config/firewall
uci set firewall.@defaults[0].flow_offloading=1; uci commit firewall
: > /etc/glversion; echo 4.7.0 > /etc/glversion
$DG health > /tmp/hl.log 2>&1; rc=$?
grep '^@' /tmp/hl.log | cut -c1-120 | sed 's/^/    /'
check "health runs to the end, findings as @level|code|fix" "[ $rc = 0 ] && grep -q '^### done' /tmp/hl.log && grep -qE '^@(ok|crit)\|(running|stopped|disabled|notable|norules|nobind)\|' /tmp/hl.log"
echo '  300  1234     0 2 65531     0     0        5  1' > /tmp/nfq.proc; : > /tmp/nfq.empty
check "health: a queue listed by the kernel = bound (the file has no size, its text is read); an empty list = not bound; no such file = not judged" "DIAG_TEST=1 DIAG_NFQ_PROC=/tmp/nfq.proc $DG _nfqbound 300 && ! DIAG_TEST=1 DIAG_NFQ_PROC=/tmp/nfq.proc $DG _nfqbound 44111 && ! DIAG_TEST=1 DIAG_NFQ_PROC=/tmp/nfq.empty $DG _nfqbound && DIAG_TEST=1 DIAG_NFQ_PROC=/tmp/nfq.none $DG _nfqbound && [ ! -s /proc/uptime ]"
# r232: the dashboard never includes client IP addresses.
(
	WORK=/tmp/net232; mkdir -p "$WORK"; YT_RAM=$WORK/yt
	sed -n '/^yt_devices()$/,/^}/p; /^pod_audit()$/,/^}/p; /^sc_capacity()$/,/^}/p' "$DG" > "$WORK/functions"
	. "$WORK/functions"
	now=$(date +%s)
	cat > "$YT_RAM.latest" <<EOF
$now 192.0.2.1 192.0.2.2 375000 tcp 1 0 1
$now 192.0.2.1 192.0.2.3 125000 tcp 0 0 0
$now 192.0.2.1 192.0.2.3 125000 udp 0 0 0
$now 2001:db8::1 2001:db8::3 250000 udp 0 0 0
1 192.0.2.4 192.0.2.2 125000 udp 0 0 0
EOF
	yt_devices > "$WORK/devices"
	[ "$(wc -l < "$WORK/devices")" -eq 3 ] && grep -q '^192.0.2.1|tcp|2|500000|1|1|' "$WORK/devices" || exit 1
	echo 192.0.2.1 > "$WORK/excluded"; echo 192.0.2.0/24 > "$WORK/poddevices"
	echo '12: from all lookup 251' > "$WORK/routes"
	cat > "$WORK/nft" <<EOF
table inet zapret2 {
 chain devmark {
 type filter hook prerouting priority -150; policy accept;
 meta mark set meta mark | 0x10000000 tproxy ip to 127.0.0.1:18488
 udp dport 53 redirect to :1053
 }
}
table inet podkop {
 chain proxy {
 type filter hook prerouting priority -150; policy accept;
 meta mark set 0x10000001
 udp dport 53 redirect to :5353
 }
}
EOF
	pod_audit > "$WORK/result"
	for name in mark chain dns route device; do grep -q "^risk|$name|" "$WORK/result" || exit 1; done
	sed -i 's/meta mark set 0x10000001/ct mark set 0x10000001/' "$WORK/nft"
	if pod_audit | grep -q '^risk|mark|'; then exit 1; fi

	# An AND assignment clears only the complement. A match reads the mask itself.
	echo '10: from all fwmark 0x100000/0x100000 lookup podkop' > "$WORK/routes"
	cat > "$WORK/nft" <<EOF
table inet PodkopTable {
 chain mangle {
 type filter hook prerouting priority -150; policy accept;
 meta mark set meta mark | 0x00100000
 meta mark & 0x00200000 != 0
 }
 chain mangle_output {
 type route hook output priority -150; policy accept;
 }
}
table inet zapret2 {
 chain devmark {
 meta mark and 0x00800000 != 0 tcp sport 443 meta mark set meta mark & 0x9fffffff
 }
}
table inet zapret2_luci_tg {
 chain luci_tgtp {
 type filter hook prerouting priority -150; policy accept;
 meta mark & 0x00100000 != 0x00000000 return
 }
}
table inet zapret2_luci_pksrv {
 chain luci_pksrv {
 type filter hook output priority -150; policy accept;
 meta mark set meta mark or 0x40000000
 }
}
EOF
	pod_audit > "$WORK/result"
	[ "$(grep -c '^risk|chain|' "$WORK/result")" = 2 ] || exit 1
	if grep -q '^risk|mark|' "$WORK/result"; then exit 1; fi
	for expr in 'set meta mark and 0xffefffff' 'set meta mark & 0xffefffff' '& 0x00100000 != 0' 'set (meta mark & 0x9fffffff) | 0x00100000'; do
		sed -i "/chain devmark {/a\\ meta mark $expr" "$WORK/nft"
		pod_audit > "$WORK/result"
		[ "$(grep -c '^risk|mark|' "$WORK/result")" = 1 ] && grep -qx 'risk|mark|meta 0x00100000 / 0x00100000' "$WORK/result" || exit 1
		sed -i '/chain devmark {/{n;d;}' "$WORK/nft"
	done
) && ok "network r232 regression" || bad "network r232 regression"


# r234: replay saved measurements and incomplete video transfers without live traffic.
(
	LITE_DIR=/tmp/lt234; mkdir -p "$LITE_DIR"
	LITE_RES=$LITE_DIR/lite.res
	rm -f "$LITE_DIR/lite.rejected" "$LITE_DIR/notes"
	sed -n '/^choices()$/,/^}/p; /^best_pos()$/,/^}/p; /^reject_choice()$/,/^}/p' "$LUCI/lite.sh" > "$LITE_DIR/lib"
	sed -n '/^video_scores()$/,/^}/p; /^family_check()$/,/^}/p; /^probe()$/,/^}/p' "$AT" >> "$LITE_DIR/lib"
	. "$LITE_DIR/lib"
	printf '%s\n' 'google|5|5|100|catalog|A' 'google|5|5|110|catalog|B' 'google|1|5|90|current|C' > "$LITE_RES"
	printf '1|3|cand|A\n2|4|cand|B\n' > "$LITE_DIR/in"
	printf '#hardmix|google|10|10|10|20|10|0|0|1|cand|A\n#hardmix|google|10|10|10|20|10|0|0|1|cand|B\n' > "$LITE_DIR/hm"
	printf '1 7500000 0.1 1.1 0 20\n1 0 0 5 timeout 20\n2 5625000 0.1 5 partial 20\n2 5625000 0.1 5 partial 20\n' > "$LITE_DIR/raw"
	video_scores "$LITE_DIR/in" "$LITE_DIR/hm" "$LITE_DIR/raw" >> "$LITE_RES"
	[ "$(best_pos google)" = 2 ] || exit 1
	echo '#endurance|google|stall|B' >> "$LITE_RES"
	[ -z "$(best_pos google)" ] || exit 1
	reject_choice google B; reject_choice google B
	[ "$(wc -l < "$LITE_DIR/lite.rejected")" = 1 ] && choices google | grep -q '^2|refused|' || exit 1
	choices google | grep -q '^3|partial|' || exit 1
	AT_DIR=$LITE_DIR; HM_PK=tls; CURLT=fixture; deadline=$(date +%s); reserve=100
	sed -n '/^yt_finalists()$/,/^}/p' "$DG" | sed "s#/tmp/zapret2.d/autotune#$LITE_DIR#g" > "$LITE_DIR/endurance"
	. "$LITE_DIR/endurance"
	echo '2 51011-51020' > "$LITE_DIR/hm.video"
	sc_api() { echo '{}'; }
	jsonfilter() { echo 'https://rr1---sn-abc.googlevideo.com/videoplayback?fixture'; }
	yt_target() { echo "$1"; }
	curl() { case "$*" in *"--local-port 51011-51020"*"--limit-rate 500000"*) echo "$response"; return "$mock_rc" ;; *) return 2 ;; esac; }
	YT_LONG=51011-51020; response='206 30000000 60'; mock_rc=0
	[ "$(yt_finalists)" = ok ] || exit 1
	mock_rc=28; response='206 512 9'
	[ "$(yt_finalists)" = stall ] || exit 1
	response='429 0 1'; mock_rc=0
	[ "$(yt_finalists)" = limited ] || exit 1
	YT_LONG=50000-50002; if yt_finalists; then exit 1; fi
	cp "$AT_DIR/in" "$AT_DIR/hm.in"
	printf '3|1|51000-51010\n4|2|51011-51020\n' > "$AT_DIR/hm.ports"
	fixture() { case "$1" in -6) echo 429 ;; *) echo 200 ;; esac; }
	family_check google media.test
	grep -qx '#family|google|4|ok|A' "$AT_DIR/notes" && grep -qx '#family|google|6|limited|B' "$AT_DIR/notes" || exit 1
	fixture() { echo '429 0.1 512'; }
	AUTOTUNE_PROBE= probe media.test tls 55000 | grep -q '^limited http=429' || exit 1
	sed -n '/^merge_results()$/,/^}/p; /^retry_profiles()$/,/^}/p' "$LUCI/lite.sh" | sed "s#/tmp/zapret2.d/lite.wider#$LITE_DIR/wider#g" > "$LITE_DIR/retry"
	. "$LITE_DIR/retry"
	stage() { :; }
	select_run() { LITE_F=$LITE_DIR/scan; }
	printf 'tls|5|5|90|current|A\nquic|2|5|10|catalog|Q\ngoogle|3|3|20|catalog|G\n' > "$LITE_RES"
	printf 'tls|1|5|20|current|A\nquic|5|5|15|catalog|R\n' > "$LITE_DIR/scan"
	retry_profiles 'tls quic' - - - standard || exit 1
	grep -qx 'tls|5|5|90|current|A' "$LITE_RES" && grep -qx 'quic|5|5|15|catalog|R' "$LITE_RES" &&
		grep -qx 'google|3|3|20|catalog|G' "$LITE_RES" || exit 1
) && ok "Lite r234 timeout, partial transfer, long stall, rejected entries and IP families" || bad "Lite r234 selection"
# r233: isolate HTTP status, loss accounting and local history.
(
	WORK=/tmp/net233; mkdir -p "$WORK"; YT_RAM=$WORK/yt
	sed -n '/^probe1()$/,/^}/p; /^device_record()$/,/^}/p; /^device_history()$/,/^}/p; /^queue_sample()$/,/^}/p; /^nfq_expected()$/,/^}/p' "$DG" > "$WORK/functions"
	sed -n '/^video_order()$/,/^}/p; /^video_scores()$/,/^}/p' "$AT" >> "$WORK/functions"
	sed -i "s#/tmp/zapret2.d/tg[.]#$WORK/tg.#g" "$WORK/functions"
	. "$WORK/functions"
	curl() { echo "$status 1 0.045 8192"; return "$result"; }
	result=0
	for pair in 403:DENIED 429:LIMIT 503:UNAVAILABLE 200:OK; do
		status=${pair%:*}; probe1 a.test 192.0.2.1 3 | grep -q "^${pair#*:}|" || exit 1
	done
	result=28; probe1 a.test 192.0.2.1 3 | grep -q '^FREEZE|' || exit 1
	nft() { printf 'table inet zapret2 {\n chain main {\n queue num 300\n chain luci_ff {\n queue num 301\n'; }
	DIAG_NFQ_PROC=$WORK/nfq
	printf '300 1 2 0 0 10 5\n301 2 1 0 0 1 0\n900 3 0 0 0 0 5\n' > "$WORK/nfq"
	queue_sample
	printf '300 1 2 0 0 11 6\n301 4 1 0 0 9 0\n900 3 0 0 0 0 8\n' > "$WORK/nfq"
	queue_sample
	grep -q '300 1 main 17 2 ' "$YT_RAM.queues" && grep -q '301 4 youtube 9 0 ' "$YT_RAM.queues" && grep -q '900 3 other 8 3 ' "$YT_RAM.queues" || exit 1
	now=$(date +%s)
	echo "$now 192.0.2.1 198.51.100.1 375000 tcp 1 0 0" > "$YT_RAM.latest"
	echo "$((now/300-6)) 192.0.2.2 tg 2 100 0 1" > "$YT_RAM.devices"
	device_record; device_record
	device_history 15 | grep -qx '192.0.2.1|tcp|1|375000|1|0' || exit 1
	if device_history 15 | grep -q '|tg|'; then exit 1; fi
	device_history 60 | grep -qx '192.0.2.2|tg|2|50|0|1' || exit 1
	if grep -q '198.51.100.1' "$YT_RAM.devices"; then exit 1; fi
	echo 881 > "$WORK/tg.pid"
	echo "881 192.0.2.3 $((now-60)) 1000 2" > "$YT_RAM.tg"
	printf '%s 0\ndevice 192.0.2.3 1 4 3 0 0 6001000 0 0\n' "$now" > "$WORK/tg.stat"
	device_record; device_record
	device_history 15 | grep -qx '192.0.2.3|tg|1|100000|0|1' || exit 1
	printf 'google|3|3|3|current|old\ngoogle|3|3|5|catalog|new\n#confirmed|google|new\n#sites|google|1|1|new\n#sites|google|1|1|old\n#video|google|50|3|1|100|old\n#video|google|90|12|2|100|new\n' > "$WORK/order"
	video_order "$WORK/order" | head -n1 | grep -q '|new$' || exit 1
	echo '#browser|google|1|2|new' >> "$WORK/order"
	video_order "$WORK/order" | head -n1 | grep -q '|old$' || exit 1
	echo '1|3|cand|tls' > "$WORK/in"
	echo '#hardmix|google|3|3|3|50|50|0|0|1|cand|tls' > "$WORK/hm"
	printf '1 7500000 0.1 4.1 0 20\n1 0 0 5 timeout 20\n' > "$WORK/raw"
	video_scores "$WORK/in" "$WORK/hm" "$WORK/raw" | grep -q '^#vcheck|google|timeout|1|0|1|' || exit 1
	if video_scores "$WORK/in" "$WORK/hm" "$WORK/raw" | grep -q '^#video|'; then exit 1; fi
	sed -i 's/timeout/changed/' "$WORK/raw"
	if video_scores "$WORK/in" "$WORK/hm" "$WORK/raw" | grep -q '^#video|'; then exit 1; fi
) && ok "network r233 regression" || bad "network r233 regression"

# r231: exercise the installed helpers with deterministic counters and DNS.
(
	WORK=/tmp/net231
	mkdir -p "$WORK"; YT_RAM=$WORK/yt
	sed -n '/^nfq_expected()$/,/^}/p; /^nfq_health()$/,/^}/p; /^yt_flows()$/,/^}/p; /^queue_sample()$/,/^}/p; /^load_sample()$/,/^}/p; /^yt_analyse()$/,/^}/p; /^yt_quality()$/,/^}/p; /^H()$/,/^}/p' "$DG" > "$WORK/functions"
	sed -n '/^video_order()$/,/^}/p; /^video_scores()$/,/^}/p; /^pre_dns_retry()$/,/^}/p' "$AT" >> "$WORK/functions"
	. "$WORK/functions"
	DIAG_NFQ_PROC=/tmp/nfq.proc
	printf 'chain main {\n tcp dport 443 queue num 300-301 bypass\n}\n' > "$WORK/rules"
	if nfq_health > "$WORK/status"; then exit 1; fi
	grep -q '^@warn|nfqmissing|-|301|main' "$WORK/status" || exit 1
	echo "301 123 4 2 65535 5 6 7 1" >> "$DIAG_NFQ_PROC"
	nfq_health > "$WORK/status" && grep -q '^@info|nfqstats|-|301|main|4|5|6' "$WORK/status" || exit 1
	unused=zapret2_r231_test
	nft add table inet "$unused" && nft add chain inet "$unused" verify &&
		nft add rule inet "$unused" verify tcp dport 9999 queue num 300-301 bypass || exit 1
	nft list table inet "$unused" | nfq_expected > "$WORK/nft.actual"
	nft delete table inet "$unused"
	[ "$(wc -l < "$WORK/nft.actual")" = 2 ] && grep -qx '301 inet/zapret2_r231_test/verify' "$WORK/nft.actual" || exit 1
	echo "    NFQUEUE range: missing listener and individual drops verified"
	load_sample
	load_sample
	[ -s "$YT_RAM.load" ] || exit 1
	DIAG_CONNTRACK=$WORK/conntrack YT_ISP=$WORK/isp
	echo 'host 2001:db8::1' > "$YT_ISP"
	echo 'ipv6 10 udp 17 10 src=2001:db8::3 dst=2001:0db8:0000:0000:0000:0000:0000:0001 sport=888 dport=443 bytes=9 src=2001:db8::1 bytes=80000' > "$DIAG_CONNTRACK"
	yt_flows | grep -q '^udp 2001:db8::3 888 ' || exit 1
	for i in 0 1 2 3 4; do
		echo "time $((100+i*8))"
		echo "tcp 192.0.2.1 1881 198.51.100.1 $i $((i*3000000))"
		echo "udp 2001:db8::1 1882 2001:db8::2 $i $((i*16000000))"
		echo "tcp 192.0.2.2 1883 198.51.100.2 $i $((i%3*3000000))"
	done > "$WORK/sample"
	awk '$1!="time" {$6=100000} {print}' "$WORK/sample" > "$WORK/stalled"
	yt_analyse 132 "$WORK/stalled" | grep -q ' 0 tcp 0 0 4$' || exit 1
	yt_analyse 132 "$WORK/sample" "$WORK/detail" > "$WORK/rates"
	grep -q '192.0.2.1 1881 198.51.100.1 tcp 375000 unknown 1 0 100 4' "$WORK/detail" || exit 1
	grep -q '375000 tcp 1 0' "$WORK/rates" && grep -q '2000000 udp 0 1' "$WORK/rates" &&
		[ "$(grep -c 'tcp 1 ' "$WORK/rates")" = 1 ] || exit 1
	now=$(date +%s)
	printf '%s 192.0.2.3 tcp 500000 0\n%s 192.0.2.3 tcp 300000 1\n1 192.0.2.3 tcp 1000 0\n' "$now" "$now" > "$YT_RAM.history"
	yt_quality | grep -qx '192.0.2.3 tcp 2 400000 1 0 0' || exit 1
	echo '1|3|cand|tls' > "$WORK/in"
	echo '#hardmix|google|3|3|3|50|50|0|0|1|cand|tls' > "$WORK/hm"
	echo '1 7500000 0.1 4.1 0 20' > "$WORK/raw"
	video_scores "$WORK/in" "$WORK/hm" "$WORK/raw" | grep -q "^#vcheck|google|insufficient|" || exit 1
	echo '1 7500000 0.1 4.1 0 20' >> "$WORK/raw"
	video_scores "$WORK/in" "$WORK/hm" "$WORK/raw" | grep -q '^#video|google|97|15.00|2|100|tls' || exit 1
	AT_DIR=$WORK EXE_DIR=$WORK AUTOTUNE_DNS=1 AUTOTUNE_DNS_FIX=1
	printf '#pre|x.test|192.0.2.9|0|2|0|3|3|addr\n#pre|bad.test|192.0.2.9|0|2|0|3|3|addr\n' > "$WORK/pre.raw"
	cat > "$WORK/diag.sh" <<'STUB'
#!/bin/sh
if [ "$1" = dnsv ]; then
	echo 'x.test|spoof|192.0.2.9|192.0.2.1'
	echo 'bad.test|stub|192.0.2.9|192.0.2.2'
else
	echo '#prectl|ok|2|2'
	echo '#pre|x.test|192.0.2.1|2|2|3|0|3|open'
	echo '#pre|bad.test|192.0.2.2|0|2|0|3|3|addr'
fi
STUB
	chmod +x "$WORK/diag.sh"
	pre_dns_retry
	[ "$(cat "$WORK/recovered")" = 'x.test|192.0.2.1' ] && grep -q 'bad.test|192.0.2.9' "$WORK/pre.raw"
) && ok "video counters, IPv6, reset, score, median expiry and isolated DNS recovery" || bad "network r231 regression"
rm -f /tmp/nfq.proc /tmp/nfq.empty
KL=/tmp/zapret2.d/diag-last
check "every check keeps its own last result: the health run is kept whole, listed with its time, its findings given for the page" "cmp -s /tmp/hl.log $KL.health && $DG last | grep -q '^kind|health|[0-9][0-9]*\$' && $DG last | grep -qx 'find|health|[0-9]*' && $DG last | grep -q '^F@info|glinet|' && $DG last health | cmp -s - /tmp/hl.log"
$DG sites nonexistent.invalid > /tmp/kl.log 2>&1; $DG sites "bad domain;" > /tmp/kl2.log 2>&1
check "kept results: another check does not touch the health one, a refused run keeps nothing, an unknown name is refused" "cmp -s /tmp/hl.log $KL.health && cmp -s /tmp/kl.log $KL.sites && $DG last | grep -q '^kind|sites|' && ! $DG last nosuch >/dev/null 2>&1 && [ \"\$($DG last | grep -c '^find|')\" = 1 ]"
mkdir -p /tmp/hsdns/127.0.0.1; echo 10.9.8.1 > /tmp/hsdns/127.0.0.1/at1.test
echo 9 > /tmp/pdrop; DIAG_TEST=1 DIAG_DNS_TEST=/tmp/hsdns DIAG_PROBE_DROP=/tmp/pdrop $DG _hsites > /tmp/hlp.log 2>&1; rm -rf /tmp/pdrop /tmp/zapret2.d/pin.new /tmp/hsdns
check "health: a site blocked by address that can be pinned comes with the fix to pin a working address" "grep -qx '@info|ipblock|pin|at1.test' /tmp/hlp.log"
check "flow offloading of the firewall reported with a fix" "grep -q '^@warn|offload-on|offload|0\$' /tmp/hl.log"
check "GL.iNet firmware recognised" "grep -q '^@info|glinet|-|4.7.0\$' /tmp/hl.log"
$DG fix offload > /tmp/hlf.log 2>&1
check "fix: offloading off in the firewall, zapret2 manages it" "[ \"\$(uci -q get firewall.@defaults[0].flow_offloading)\" = 0 ] && [ \"\$(uci -q get zapret2.config.FLOWOFFLOAD)\" = software ] && grep -q '^FLOWOFFLOAD=software' /opt/zapret2/config"
$DG health > /tmp/hl2.log 2>&1
check "after the fix: no offloading warning" "! grep -q 'offload-on' /tmp/hl2.log && grep -q '^@ok|offload-zapret|-|software\$' /tmp/hl2.log"
check "unknown fix refused" "! $DG fix nosuch >/dev/null 2>&1"
rm -f /etc/glversion
uci set zapret2.config.FLOWOFFLOAD=donttouch; uci commit zapret2; $LUCI/safe-apply.sh apply 0 sync >/dev/null 2>&1
$DG health > /tmp/hl3.log 2>&1
check "stock OpenWrt: no GL.iNet finding, offloading off" "! grep -q glinet /tmp/hl3.log && grep -q '^@ok|offload-off|' /tmp/hl3.log"

rm -rf /tmp/ytfx; mkdir -p /tmp/ytfx
echo '10.1.2.3 => testisp-abc1 (10.1.2.0/24)' > /tmp/ytfx/map
echo '{"url":"https://rr2---sn-tsta-x1.googlevideo.com/videoplayback?expire=1&mn=sn-tsta-x1%2Csn-tstb&ms=au"}' > /tmp/ytfx/player
# No public video, credentials or minute-long sleeps in this fixture.
(
	sed -n '/^yt_matrix()$/,/^}/p; /^yt_target()$/,/^}/p; /^yt_pair()$/,/^}/p; /^yt_load()$/,/^}/p' "$DG" > /tmp/yt-load.sh
	. /tmp/yt-load.sh
	sc_api() { echo '{"streamingData":{"adaptiveFormats":[{"itag":140,"url":"https://invalid/"},{"itag":136,"url":"https://rr1---sn-test.googlevideo.com/videoplayback?fake"}]}}'; }
	sleep() { :; }
	curl() {
		case "$*" in *"https://rr1---sn-test.googlevideo.com/videoplayback?fake") ;; *) exit 2 ;; esac
		case "$*" in
			*redirect_url*) [ -z "$unsafe" ] || echo https://example.invalid/path; return 0 ;;
			*--next*)
				case "$*" in *--max-filesize\ 1000000\ *) for item in 1 2 3 4 5; do echo '206 1 1000000 1 0.1 192.0.2.44 0'; done; return 0 ;; esac
				echo "206 1 6000000 0.5 192.0.2.44"
				echo "206 $reconnected 3750000 10 192.0.2.44"
				return 28 ;;
		esac
		if [ -n "$redirect" ]; then echo "302 0"; return 35; fi
		if [ -n "$slow" ]; then echo "206 1024"; return 28; fi
		while [ "$1" != --max-filesize ] && [ "$#" -gt 0 ]; do shift; done
		echo "206 $2"
	}
	[ "$(yt_load 1440)" = "done 1440 90000000 12 0 0 0" ] &&
	[ "$(yt_load 2160)" = "done 2160 187500000 12 0 0 0" ] &&
	[ "$(slow=1 yt_load 1440)" = "done 1440 12288 0 12 12 28" ] &&
	[ "$(redirect=1 yt_load 1440)" = "done 1440 0 0 12 12 35" ] &&
	[ "$(yt_load matrix | wc -l)" = 11 ] &&
	[ "$(unsafe=1 yt_load matrix)" = unavailable ] &&
	[ "$(reconnected=0 yt_load pair)" = "pair 96.00 3.00 3750000 28 0 0" ] &&
	[ "$(reconnected=1 yt_load pair)" = unavailable ] &&
	! yt_load 1080
) && ok "video-only load targets, stalled ranges and invalid mode" || bad "video load check"
cp /etc/hosts /tmp/hosts.yt
for i in 1 2 3; do echo "$STUB_IP rr$i---sn-tsta-x1.googlevideo.com"; echo "$STUB_SILENT rr$i---sn-tstb.googlevideo.com"; done >> /etc/hosts
echo "$STUB_IP www.youtube.com" >> /etc/hosts
echo "$STUB_IP dpi.test" >> /etc/hosts
echo "198.18.0.5 px.test" >> /etc/hosts
DIAG_YT_SVC='at2.test|thumbs rr2---sn-tstb.googlevideo.com|ads nosuch.invalid|app dpi.test|page px.test|app' DIAG_NEUTRAL_SNI=at1.test DIAG_YT_TEST=/tmp/ytfx DIAG_CURL_OPT=-k DIAG_TMO=2 $DG youtube > /tmp/yt.log 2>&1; rc=$?
sed 's/^/    /' /tmp/yt.log | cut -c1-150
check "YouTube check: the cache the address is mapped to, the clusters from YouTube's own answer" "[ $rc = 0 ] && grep -qx '@info|yt-map-isp|-|testisp-abc1' /tmp/yt.log && grep -q '^servers YouTube names for this address: sn-tsta-x1 sn-tstb' /tmp/yt.log && grep -q '^@ok|yt-front|-|' /tmp/yt.log"
check "YouTube check: the provider's cache opens; the Google server silent under any name is filtered by address" "grep -q '^@ok|yt-cache|-|rr1---sn-tsta-x1.googlevideo.com|' /tmp/yt.log && grep -qx '@crit|yt-addr-dead|-|rr1---sn-tstb.googlevideo.com|4' /tmp/yt.log && [ \$(grep -v '|yt-svc' /tmp/yt.log | grep -c '^@.*googlevideo') = 2 ]"
check "YouTube check: the Google-owned servers kept for the scheduled check, its own firewall table gone" "grep -qx 'rr1---sn-tstb.googlevideo.com $STUB_SILENT' /tmp/zapret2.d/yt-nodes && ! nft list tables | grep -q zapret2_diag_raw"
check "YouTube check: every other host of a session - one short line each, a finding only for one that did not open every time" "grep -qx '@crit|yt-svc-dead|-|rr2---sn-tstb.googlevideo.com|$STUB_SILENT|3|ads|addr' /tmp/yt.log && grep -qx '@info|yt-svc-nodns|-|nosuch.invalid|app' /tmp/yt.log && grep -qE '^  at2.test +$STUB_IP +3/3 +[0-9]+ ms \\| 2/2 3/3 = open\$' /tmp/yt.log && ! grep -q '^@ok|yt-svc|' /tmp/yt.log"
check "YouTube check: the hosts that opened every time in one summary, by what the way without zapret2 said" "grep -qx '@ok|yt-svc-sum|-|1|3||at2.test|||px.test' /tmp/yt.log"
check "YouTube check: each host also without zapret2 - a name the provider blocks told from an address it filters" "grep -qx '@crit|yt-svc-dead|-|dpi.test|$STUB_IP|3|page|name' /tmp/yt.log && grep -qE '^  dpi.test +$STUB_IP +0/3 +0 ms \\| 0/2 3/3 = name\$' /tmp/yt.log"
check "YouTube check: a stand-in address of a proxy on the router is said and not probed" "grep -qE '^  px.test +198.18.0.5 +a proxy on the router\$' /tmp/yt.log && ! grep -q '^  px.test.* ms' /tmp/yt.log"
check "YouTube check: the control - a name nobody blocks opens without zapret2, so silence there means a filter" "grep -qx '@ok|yt-rawok|-|at1.test|2|2' /tmp/yt.log"
check "YouTube check: every server of every cluster listed with its address - rr1, rr2, ... up to the first name without one" "grep -qx '  sn-tsta-x1 (provider.s cache): 3 servers - $STUB_IP $STUB_IP $STUB_IP' /tmp/yt.log && grep -qx '  sn-tstb (Google): 3 servers - $STUB_SILENT $STUB_SILENT $STUB_SILENT' /tmp/yt.log"
echo '{"contents":[{"videoId":"vid00000003"},{"videoId":"vid00000003"}]}' > /tmp/ytfx/next
echo '{"url":"https://rr1---sn-tstc-y3.googlevideo.com/videoplayback?expire=1&mn=sn-tstc-y3&ms=au"}' > /tmp/ytfx/player.vid00000003
{ echo "127.0.0.10 rr1---sn-tstc-y3.googlevideo.com"; echo "$STUB_IP rr2---sn-tstc-y3.googlevideo.com"; } >> /etc/hosts
DIAG_YT_SVC='at2.test|thumbs' DIAG_NEUTRAL_SNI=at1.test DIAG_YT_TEST=/tmp/ytfx DIAG_CURL_OPT=-k DIAG_TMO=2 $DG youtube > /tmp/yt4.log 2>&1
grep -E '^servers|^  sn-|^  rr' /tmp/yt4.log | sed 's/^/    /'
check "YouTube check: a cluster named only for a video YouTube offers next is found and listed; every cache server kept (also one not checked), one of every cluster checked" "grep -q '^servers YouTube names for this address: sn-tsta-x1 sn-tstb sn-tstc-y3' /tmp/yt4.log && grep -qx '  sn-tstc-y3 (provider.s cache): 2 servers - 127.0.0.10 $STUB_IP' /tmp/yt4.log && grep -q '^rr3---sn-tsta-x1.googlevideo.com ' /tmp/zapret2.d/yt-isp && grep -q '^rr2---sn-tstc-y3.googlevideo.com ' /tmp/zapret2.d/yt-isp && grep -qE '^  rr1---sn-tstc-y3.googlevideo.com +127.0.0.10 ' /tmp/yt4.log"
rm -f /tmp/ytfx/next /tmp/ytfx/player.vid00000003 /tmp/yt4.log; sed -i '/ rr[12]---sn-tstc-y3.googlevideo.com$/d' /etc/hosts
YA=/etc/zapret2-luci/ytauto.last; rm -f $YA /etc/zapret2-luci/ytauto.off /tmp/zapret2.d/ytauto.*
ya() { DIAG_ZAP_PIDS=/tmp/zappids DIAG_YT_AUTO_FG=1 DIAG_TEST_NOW=$1 DIAG_YT_SVC='at2.test|thumbs' DIAG_NEUTRAL_SNI=at1.test DIAG_YT_TEST=/tmp/ytfx DIAG_CURL_OPT=-k DIAG_TMO=2 $DG ytauto tick > /tmp/ya.log 2>&1; }
echo '101 102' > /tmp/zappids; ya 1000000
check "auto YouTube check: zapret2 has just started - nothing in its first minute" "[ ! -f $YA ] && [ ! -s /tmp/zapret2.d/ytauto.log ]"
ya 1000060
check "auto YouTube check: a minute after the start it runs, its findings kept, the time kept in /etc" "[ \"\$(cat $YA)\" = 1000060 ] && grep -q '^### YouTube check' /tmp/zapret2.d/ytauto.log && grep -q '^@crit|yt-addr-dead|' /tmp/zapret2.d/ytauto.log && $DG ytauto status | grep -qx 'last|1000060' && $DG ytauto status | grep -q '^@crit|yt-addr-dead|'"
echo '201 202' > /tmp/zappids; ya 1003600; ya 1003660
check "auto YouTube check: another restart within the day - no check" "[ \"\$(cat $YA)\" = 1000060 ] && grep -q 'once a day' /tmp/ya.log"
at_fake; echo '301 302' > /tmp/zappids; ya 1090000; ya 1090060
check "auto YouTube check: a strategy selection runs - not now, the restart still waits" "[ \"\$(cat $YA)\" = 1000060 ] && grep -q 'strategy selection' /tmp/ya.log"
at_unfake; ya 1090120
check "auto YouTube check: a restart a day later is checked when nothing else runs" "[ \"\$(cat $YA)\" = 1090120 ]"
$DG ytauto off > /tmp/ya.log 2>&1; echo '401 402' > /tmp/zappids; ya 1200000; ya 1200060
check "auto YouTube check: switched off - no check, the status says off; on again" "[ \"\$(cat $YA)\" = 1090120 ] && $DG ytauto status | grep -qx 'auto|off' && $DG ytauto on >/dev/null 2>&1 && $DG ytauto status | grep -qx 'auto|on'"
rm -f $YA /tmp/zapret2.d/ytauto.* /tmp/zappids /tmp/ya.log
echo "$STUB_SILENT ctl.test" >> /etc/hosts
DIAG_YT_SVC='at2.test|thumbs' DIAG_NEUTRAL_SNI=ctl.test DIAG_YT_TEST=/tmp/ytfx DIAG_CURL_OPT=-k DIAG_TMO=2 $DG youtube > /tmp/yt2.log 2>&1
check "YouTube check: a control that fails = the way without zapret2 is not trusted, no server is called filtered by address" "grep -qx '@warn|yt-rawbad|-|ctl.test' /tmp/yt2.log && ! grep -q 'yt-addr' /tmp/yt2.log && grep -q '^@warn|yt-name-bad|-|rr1---sn-tstb.googlevideo.com|0|4' /tmp/yt2.log && grep -qx '@ok|yt-svc-sum|-|1|1||||at2.test|' /tmp/yt2.log && ! nft list tables | grep -q zapret2_diag_raw"
echo '{}' > /tmp/ytfx/player
DIAG_YT_TEST=/tmp/ytfx DIAG_CURL_OPT=-k DIAG_TMO=2 $DG youtube > /tmp/yt2.log 2>&1
check "YouTube check: YouTube names no server and none is given = said, nothing measured" "grep -qx '@warn|yt-nonames|-' /tmp/yt2.log && ! grep -q 'googlevideo' /tmp/yt2.log"
DIAG_YT_TEST=/tmp/ytfx DIAG_CURL_OPT=-k DIAG_TMO=2 $DG youtube 'rr1---sn-tsta-x1.googlevideo.com,bad;name' > /tmp/yt2.log 2>&1
check "YouTube check: a server named by hand is checked, a bad name is not run" "grep -qx '@info|yt-noapi|-' /tmp/yt2.log && grep -q '^@ok|yt-cache|-|rr1---sn-tsta-x1.googlevideo.com|' /tmp/yt2.log && ! grep -q 'bad;name' /tmp/yt2.log"

echo 'aa:bb:cc:dd:ee:10' > /tmp/schosts; export DIAG_SC_HOSTS=/tmp/schosts
echo 'aa:bb:cc:dd:ee:10 192.168.8.10' > /tmp/schostips; export DIAG_SC_HOSTIPS=/tmp/schostips
SCM=/etc/zapret2-luci/skipcache.modes
rm -f $SCM /etc/zapret2-luci/skipcache.devices
check "skip the cache: nothing built before it is applied, every device automatic by default, the cache servers of the check offered" "$DG skipcache status | grep -qx 'sc|off' && $DG skipcache status | grep -qx 'default|auto' && $DG skipcache status | grep -q '^dev|aa:bb:cc:dd:ee:10|-|auto|on|' && $DG skipcache status | grep -q '^found|rr1---sn-tsta-x1.googlevideo.com'"
$DG skipcache apply > /tmp/sc.log 2>&1; rc=$?
nft list table inet zapret2_luci_skipcache > /tmp/sc.nft 2>&1
grep -E 'hook|reject|ee:10.*cn' /tmp/sc.nft | sed 's/^[[:space:]]*/    /'
check "skip the cache, fully automatic: the known device tested (the cache refused for it every time until the verdict, counted), a device nobody knows left alone, a check every minute" "[ $rc = 0 ] && grep -qx '${STUB_IP%.*}.0/24' /etc/zapret2-luci/skipcache.nets && grep -q 'hook forward' /tmp/sc.nft && grep -qF 'ether saddr aa:bb:cc:dd:ee:10 ip daddr @cache tcp dport 443 counter packets 0 bytes 0 reject with tcp reset comment \"aa:bb:cc:dd:ee:10|rt\"' /tmp/sc.nft && grep -qF 'ether saddr aa:bb:cc:dd:ee:10 ip daddr @cache tcp dport 443 ct state new counter' /tmp/sc.nft && ! grep -q 'limit' /tmp/sc.nft && ! grep -qF 'comment \"*|rt\"' /tmp/sc.nft && grep -q '^\\* \\* \\* \\* \\* .*diag.sh tick .*zapret2-luci-skipcache' /etc/crontabs/root"
$DG skipcache on > /tmp/sc.log 2>&1; rc=$?
nft list table inet zapret2_luci_skipcache > /tmp/sc.nft 2>&1
check "skip the cache: on = every device without a mode of its own refused, a device nobody knows too" "[ $rc = 0 ] && grep -qF 'ip daddr @cache tcp dport 443 counter packets 0 bytes 0 reject with tcp reset comment \"*|rt\"' /tmp/sc.nft && grep -qF 'ip daddr @cache udp dport 443 counter packets 0 bytes 0 reject' /tmp/sc.nft && $DG skipcache status | grep -qx 'default|on' && $DG skipcache status | grep -q '^dev|aa:bb:cc:dd:ee:10|-|on|on|'"
nft delete table inet zapret2_luci_skipcache
ACTION=ifup sh /etc/hotplug.d/iface/91-zapret2-luci
check "skip the cache: after a boot the hotplug hook puts the table back" "nft list table inet zapret2_luci_skipcache >/dev/null 2>&1 && $DG skipcache status | grep -qx 'sc|on'"
$DG skipcache mode AA-BB-CC-DD-EE-01 auto > /tmp/sc.log 2>&1; rc1=$?
$DG skipcache mode 192.168.8.77 off > /tmp/sc.log 2>&1; rc2=$?
nft list chain inet zapret2_luci_skipcache luci_screfuse > /tmp/sc.nft 2>&1
grep -E 'saddr|@cache' /tmp/sc.nft | sed 's/^[[:space:]]*/    /'
check "skip the cache per device: automatic starts with the cache refused, off lets it pass, both before the rule of every other device" "[ $rc1 = 0 ] && [ $rc2 = 0 ] && $DG skipcache status | grep -q '^dev|aa:bb:cc:dd:ee:01|auto|auto|on|[0-9]*|testing' && $DG skipcache status | grep -q '^dev|192.168.8.77|off|off|off|' && [ \$(grep -n 'ether saddr aa:bb:cc:dd:ee:01 ip daddr @cache tcp dport 443 counter' /tmp/sc.nft | cut -d: -f1) -lt \$(grep -nF 'comment \"*|rt\"' /tmp/sc.nft | cut -d: -f1) ] && grep -q 'ip saddr 192.168.8.77 ip daddr @cache accept' /tmp/sc.nft"
check "skip the cache: the counters of every device from the table, summed per protocol" "$DG skipcache status | grep -qx 'cnt|aa:bb:cc:dd:ee:01|0|0|0|0|0|0|0' && $DG skipcache status | grep -qx 'cnt|aa:bb:cc:dd:ee:10|0|0|0|0|0|0|0' && $DG skipcache status | grep -qx 'refused|0|0'"
echo 'aa:bb:cc:dd:ee:01|5|2|0|0|0|5|2' > /tmp/scc
DIAG_SC_COUNTERS=/tmp/scc $DG skipcache tick > /tmp/sc.log 2>&1
nft list chain inet zapret2_luci_skipcache luci_screfuse > /tmp/sc.nft 2>&1
check "automatic: a device that keeps knocking at the refused cache and never goes to Google gets the cache, with the reason" "$DG skipcache status | grep -q '^dev|aa:bb:cc:dd:ee:01|auto|auto|off|[0-9]*|refused 7 times, not one connection to Google' && grep -q 'ether saddr aa:bb:cc:dd:ee:01 ip daddr @cache accept' /tmp/sc.nft"
$DG skipcache mode aa:bb:cc:dd:ee:01 auto >/dev/null 2>&1
echo 'aa:bb:cc:dd:ee:01|5|2|0|1|0|5|2' > /tmp/scc
DIAG_SC_COUNTERS=/tmp/scc $DG skipcache tick > /tmp/sc.log 2>&1
check "automatic again: tested once more; a device that went to Google even once after the refusals keeps the cache refused" "$DG skipcache status | grep -q '^dev|aa:bb:cc:dd:ee:01|auto|auto|on|'"
echo 'aa:bb:cc:dd:ee:01|2|1|0|0|0|2|1' > /tmp/scc
DIAG_SC_COUNTERS=/tmp/scc $DG skipcache tick > /tmp/sc.log 2>&1
check "automatic: fewer than 6 refusals = no verdict yet" "$DG skipcache status | grep -q '^dev|aa:bb:cc:dd:ee:01|auto|auto|on|'"
# Force a rebuild by simulating an external change to the live chain.
nft add rule inet zapret2_luci_skipcache luci_screfuse counter
DIAG_SC_COUNTERS=/tmp/scc $DG skipcache apply > /tmp/sc.log 2>&1
DIAG_SC_COUNTERS=/tmp/scc $DG skipcache tick > /tmp/sc.log 2>&1
check "automatic: the refusals counted before the table was built again are kept - 3 before and 3 after make the verdict" "$DG skipcache status | grep -q '^dev|aa:bb:cc:dd:ee:01|auto|auto|off|[0-9]*|refused 6 times, not one connection to Google'"
$DG skipcache mode aa:bb:cc:dd:ee:01 auto >/dev/null 2>&1
echo 'aa:bb:cc:dd:ee:01|3|0|0|0|0|3|0' > /tmp/scc
DIAG_SC_SAVE_EVERY=0 DIAG_SC_COUNTERS=/tmp/scc $DG skipcache tick > /tmp/sc.log 2>&1
check "automatic: a change of the device starts its count again; the tick saves the sums in /etc" "$DG skipcache status | grep -q '^dev|aa:bb:cc:dd:ee:01|auto|auto|on|' && grep -q '^aa:bb:cc:dd:ee:01|auto,on,[0-9]*|3|0|0|0|0|3|0\$' /etc/zapret2-luci/skipcache.saved"
nft delete table inet zapret2_luci_skipcache; rm -f /tmp/zapret2.d/sc.built /tmp/zapret2.d/sc.saved /tmp/zapret2.d/sc.keys /tmp/zapret2.d/sc.saveat
ACTION=ifup sh /etc/hotplug.d/iface/91-zapret2-luci
echo 'aa:bb:cc:dd:ee:01|2|1|0|0|0|2|1' > /tmp/scc
DIAG_SC_COUNTERS=/tmp/scc $DG skipcache tick > /tmp/sc.log 2>&1
check "automatic: after a boot the saved 3 and the new table's 3 make the verdict" "$DG skipcache status | grep -q '^dev|aa:bb:cc:dd:ee:01|auto|auto|off|[0-9]*|refused 6 times'"
nft delete table inet zapret2_luci_skipcache
$DG skipcache tick > /tmp/sc.log 2>&1
check "automatic: the table gone by itself - the next check puts it back" "grep -q 'the table put back' /tmp/sc.log && nft list chain inet zapret2_luci_skipcache luci_screfuse >/dev/null 2>&1"
$DG skipcache mode aa:bb:cc:dd:ee:01 auto >/dev/null 2>&1
echo 'aa:bb:cc:dd:ee:11' >> /tmp/schosts
$DG skipcache tick > /tmp/sc.log 2>&1
check "automatic: a device that joins is counted and decided as well (the next check rebuilds)" "grep -q 'rebuilt for the devices' /tmp/sc.log && nft list chain inet zapret2_luci_skipcache luci_sccount | grep -q 'ether saddr aa:bb:cc:dd:ee:11 ' && $DG skipcache status | grep -q '^dev|aa:bb:cc:dd:ee:11|-|on|on|'"
check "skip the cache per device: bad entries refused (shell text, IPv6 - the cache is IPv4, a mode nobody knows)" "! $DG skipcache mode 'bad;x' on >/dev/null 2>&1 && ! $DG skipcache mode 2001:db8::1 on >/dev/null 2>&1 && ! $DG skipcache mode aa:bb:cc:dd:ee:01 bogus >/dev/null 2>&1"
$DG skipcache mode aa:bb:cc:dd:ee:01 default >/dev/null 2>&1
check "skip the cache: 'as the others' - the device follows every other device again" "$DG skipcache status | grep -q '^dev|aa:bb:cc:dd:ee:01|-|on|on|'"
printf '%s\n' 'aa:bb:cc:dd:ee:03|off|off|1|excluded by hand|' '*|on|on|1||' > $SCM
$DG skipcache apply > /tmp/sc.log 2>&1
nft list chain inet zapret2_luci_skipcache luci_screfuse > /tmp/sc.nft 2>&1
check "skip the cache: the files of an older build work as they are (the switch on for every device, an excluded device with the cache)" "$DG skipcache status | grep -qx 'default|on' && grep -q 'ether saddr aa:bb:cc:dd:ee:03 ip daddr @cache accept' /tmp/sc.nft && grep -qF 'comment \"*|rt\"' /tmp/sc.nft"
rm -f $SCM
echo 'aa:bb:cc:dd:ee:05' > /etc/zapret2-luci/skipcache.devices
$DG skipcache status > /tmp/sc.log 2>&1
check "skip the cache: an older device list taken over as modes (its devices on, every other device off)" "grep -q '^dev|aa:bb:cc:dd:ee:05|on|on|on|' /tmp/sc.log && grep -qx 'default|off' /tmp/sc.log && [ ! -f /etc/zapret2-luci/skipcache.devices ]"
$DG fastfail mode others off >/dev/null 2>&1
rm -f /etc/zapret2-luci/pin.list /tmp/zapret2.d/pin.new
$DG skipcache off > /tmp/sc.log 2>&1
check "skip the cache: off for everybody - no table, no automatic mode, no task, the hook does nothing then" "$DG ytauto off >/dev/null 2>&1 && ! nft list table inet zapret2_luci_skipcache >/dev/null 2>&1 && $DG skipcache status | grep -qx 'default|off' && ! $DG skipcache status | grep -q '^dev|.*|auto|' && ! grep -q zapret2-luci-skipcache /etc/crontabs/root && { ACTION=ifup sh /etc/hotplug.d/iface/91-zapret2-luci; ! nft list table inet zapret2_luci_skipcache >/dev/null 2>&1; }"
$DG ytauto on >/dev/null 2>&1; mv /tmp/zapret2.d/yt-isp /tmp/yt-isp.keep; rm -f /etc/zapret2-luci/skipcache.nets
$DG skipcache on > /tmp/sc.log 2>&1; rc=$?
check "skip the cache: on refused before a cache server is known; only its verbs" "[ $rc != 0 ] && grep -q 'run the YouTube check first' /tmp/sc.log && ! nft list table inet zapret2_luci_skipcache >/dev/null 2>&1 && ! $DG skipcache 'on;id' >/dev/null 2>&1"
rm -f $SCM /tmp/zapret2.d/sc.disc
echo '{"url":"https://rr2---sn-tsta-x1.googlevideo.com/videoplayback?expire=1&mn=sn-tsta-x1%2Csn-tstb&ms=au"}' > /tmp/ytfx/player
DIAG_YT_TEST=/tmp/ytfx $DG skipcache tick > /tmp/sc.log 2>&1
check "automatic: no cache server known - the check asks YouTube for them by itself and builds the table" "grep -q 'the cache found' /tmp/sc.log && grep -q '^rr1---sn-tsta-x1.googlevideo.com ' /tmp/zapret2.d/yt-isp && nft list table inet zapret2_luci_skipcache >/dev/null 2>&1 && grep -qx '${STUB_SILENT%.*}.0/24' /etc/zapret2-luci/skipcache.gnets"
[ -f /tmp/yt-isp.keep ] && mv /tmp/yt-isp.keep /tmp/zapret2.d/yt-isp
$DG skipcache off >/dev/null 2>&1; rm -f $SCM /tmp/sc.log /tmp/sc.nft /tmp/scc /tmp/zapret2.d/sc.disc
FFCD=/opt/zapret2/init.d/openwrt/custom.d/50-luci-fastfail; FFN=/etc/zapret2-luci/fastfail.nets
[ -f $FFN ] && cp $FFN /tmp/ffn.keep
rm -f /etc/zapret2-luci/fastfail.modes /tmp/zapret2-fastfail.dev
mkdir -p $(dirname $FFCD); cp /usr/share/zapret2-luci/fastfail.custom $FFCD; echo '74.125.104.0/24' > $FFN
$DG fastfail mode others on > /tmp/ffd.log 2>&1; rc=$?
$DG fastfail mode aa:bb:cc:dd:ee:02 off > /tmp/ffd.log 2>&1; rc2=$?
nft list table inet zapret2_luci_ffdev > /tmp/ffd.nft 2>&1
grep -E 'saddr|daddr' /tmp/ffd.nft | sed 's/^[[:space:]]*/    /'
check "watcher on: every device marked by one rule (counted), an excluded device returns before it, the queue rule takes only marked ones" "[ $rc = 0 ] && [ $rc2 = 0 ] && grep -qF 'ip daddr 74.125.104.0/24 tcp dport 443 counter packets 0 bytes 0 ct mark set ct mark | 0x00400000 comment \"*\"' /tmp/ffd.nft && [ \$(grep -n 'ether saddr aa:bb:cc:dd:ee:02 ip daddr 74.125.104.0/24 tcp dport 443 return' /tmp/ffd.nft | cut -d: -f1) -lt \$(grep -nF 'comment \"*\"' /tmp/ffd.nft | cut -d: -f1) ] && ! grep -q 'ee:10' /tmp/ffd.nft && grep -q 'ct mark and 0x00400000 != 0 ct reply packets 1-12 queue' $FFCD && $DG fastfail status | grep -q '^dev|aa:bb:cc:dd:ee:02|off|off|off|' && $DG fastfail status | grep -q '^dev|aa:bb:cc:dd:ee:10|-|on|on|' && $DG fastfail status | grep -qx 'fcnt|\\*|0'"
printf '%s\n' '192.168.8.10 9 3 6 1 0' > /tmp/zapret2-fastfail.dev
$DG tick > /tmp/ffd.log 2>&1
check "watcher: the minute's check decides nothing per device (6 resets, back after 1: still watched), the counters shown" "$DG fastfail status | grep -q '^dev|aa:bb:cc:dd:ee:10|-|on|on|' && $DG fastfail status | grep -qx 'fdev|aa:bb:cc:dd:ee:10|6|1|9|0' && ! grep -q '^aa:bb:cc:dd:ee:10|' /etc/zapret2-luci/fastfail.modes"
check "watcher per device: excluded (off) or as the switch (default) only - no automatic mode" "! $DG fastfail mode aa:bb:cc:dd:ee:10 auto >/dev/null 2>&1 && ! $DG fastfail mode aa:bb:cc:dd:ee:10 on >/dev/null 2>&1 && ! $DG fastfail mode others auto >/dev/null 2>&1"
$DG fastfail mode aa:bb:cc:dd:ee:02 default >/dev/null 2>&1; $DG fastfail mode others off >/dev/null 2>&1
nft list table inet zapret2_luci_ffdev > /tmp/ffd.nft 2>&1
check "watcher off for everybody: nothing marked, the device included again has no rule" "! grep -qF 'comment \"*\"' /tmp/ffd.nft && ! grep -q 'ee:02' /tmp/ffd.nft"
rm -f $FFCD; $DG fastfail devapply >/dev/null 2>&1
check "watcher off: the marking table goes with it" "! nft list table inet zapret2_luci_ffdev >/dev/null 2>&1"
if [ -f /tmp/ffn.keep ]; then mv /tmp/ffn.keep $FFN; else rm -f $FFN; fi
rm -f /tmp/ffd.log /tmp/ffd.nft /tmp/schosts /tmp/schostips /etc/zapret2-luci/fastfail.modes /tmp/zapret2-fastfail.dev
unset DIAG_SC_HOSTS DIAG_SC_HOSTIPS

PL=/etc/zapret2-luci/pin.list; PH=/tmp/hosts/zapret2-luci-pin; PCL=/tmp/pin.calls; PD=/tmp/pindns
rm -rf $PD; mkdir -p $PD/127.0.0.1 $PD/cloudflare $PD/google $PD/adguard
rm -f $PL /etc/zapret2-luci/pin.off /tmp/zapret2.d/pin.new $PH $PCL /tmp/zapret2.d/pin.lock
echo 10.9.9.1 > $PD/127.0.0.1/api.pin.test      # the router's DNS: an address that is filtered
echo 10.9.9.2 > $PD/cloudflare/api.pin.test     # another resolver: a working one
echo 10.9.9.3 > $PD/127.0.0.1/www.pin.test      # a sibling name of the same service
printf '%s\n' '#!/bin/sh' 'if grep -qx "$2" /tmp/pin.good 2>/dev/null; then echo "$3 $3 40"; else echo "0 $3 0"; fi' > /tmp/pinprobe.sh; chmod +x /tmp/pinprobe.sh
printf '%s\n' 10.9.9.2 10.9.9.3 > /tmp/pin.good
PT="env DIAG_DNS_TEST=$PD DIAG_PIN_PROBE=/tmp/pinprobe.sh DIAG_PIN_CALLS=$PCL"
$PT $DG pin add api.pin.test > /tmp/pin.log 2>&1; rc=$?
sed 's/^/    /' /tmp/pin.log
check "working addresses: the DNS address dead - an address of another resolver that answers 3/3 is pinned, dnsmasq answers it (a hosts file in /tmp/hosts, one HUP), the decision with numbers" "[ $rc = 0 ] && grep -q '^api.pin.test|user|[0-9]*|10.9.9.2|[0-9]*|10.9.9.1|the address from DNS 10.9.9.1 answered 0/3, 10.9.9.2 answered 3/3' $PL && grep -qx '10.9.9.2 api.pin.test' $PH && [ \"\$(cat $PCL)\" = hup ] && grep -q 'pinned to 10.9.9.2' /tmp/pin.log"
$PT $DG pin check > /tmp/pin.log 2>&1
check "working addresses: a pinned address that still answers is kept, dnsmasq left alone" "grep -q '^api.pin.test|user|[0-9]*|10.9.9.2|' $PL && [ \"\$(cat $PCL)\" = hup ] && grep -q '10.9.9.2 (pinned) answers' /tmp/pin.log"
echo 10.9.9.3 > /tmp/pin.good
$PT $DG pin check > /tmp/pin.log 2>&1
check "working addresses: the pinned address stops answering - one of a sibling name of the service is pinned, dnsmasq re-reads the file (HUP, no restart)" "grep -q '^api.pin.test|user|[0-9]*|10.9.9.3|' $PL && grep -qx '10.9.9.3 api.pin.test' $PH && [ \"\$(tr '\n' ' ' < $PCL)\" = 'hup hup ' ]"
: > /tmp/pin.good
$PT $DG pin check > /tmp/pin.log 2>&1
check "working addresses: nothing answers any more - the pin goes with its hosts file (the name left to DNS), said why" "grep -q '^api.pin.test|user|[0-9]*|-|.*stopped answering' $PL && [ ! -f $PH ] && [ \"\$(tr '\n' ' ' < $PCL)\" = 'hup hup hup ' ]"
echo 10.9.9.1 > /tmp/pin.good
$PT $DG pin check > /tmp/pin.log 2>&1
check "working addresses: the address from DNS answers again - nothing pinned, said so" "grep -q '^api.pin.test|user|[0-9]*|-||10.9.9.1|the address from DNS works (3/3)' $PL && [ ! -f $PH ]"
check "working addresses: refused - googlevideo names (the video servers are nodes of their own), a bad name, a bad verb" "! $DG pin add rr1---sn-x.googlevideo.com >/dev/null 2>&1 && ! $DG pin add 'bad;x' >/dev/null 2>&1 && ! $DG pin 'on;id' >/dev/null 2>&1"
echo 10.9.9.2 > /tmp/pin.good; echo 10.9.9.9 > $PD/127.0.0.1/api.pin.test
$PT $DG pin check > /tmp/pin.log 2>&1
$PT $DG pin off > /tmp/pin.log 2>&1
check "working addresses off: no hosts file, status off; the names and the pin kept" "[ ! -f $PH ] && $PT $DG pin status | grep -qx 'pin|off' && grep -q '^api.pin.test|user|[0-9]*|10.9.9.2|' $PL"
$PT $DG pin on > /tmp/pin.log 2>&1
check "working addresses on: the pins answered again, the status lists every name" "grep -qx '10.9.9.2 api.pin.test' $PH && $PT $DG pin status | grep -qx 'pin|on' && $PT $DG pin status | grep -q '^dom|api.pin.test|user|[0-9]*|10.9.9.2|' && $PT $DG pin status | grep -qx 'dnsmasq|ok'"
echo 10.9.9.5 > $PD/127.0.0.1/app.pin.test; echo 10.9.9.6 > $PD/google/app.pin.test; echo 10.9.9.6 >> /tmp/pin.good
echo 'app.pin.test|pre' >> /tmp/zapret2.d/pin.new
t0=$( grep '^api.pin.test|' $PL | cut -d'|' -f3 )
$PT $DG tick > /tmp/pin.log 2>&1
check "working addresses: the tick merges a noted name and looks for it at once; a name checked within 30 minutes is not due; the minute task stays" "grep -q '^app.pin.test|pre|[0-9]*|10.9.9.6|' $PL && grep -qx '10.9.9.6 app.pin.test' $PH && [ \"\$(grep '^api.pin.test|' $PL | cut -d'|' -f3)\" = \"$t0\" ] && [ ! -s /tmp/zapret2.d/pin.new ] && grep -q 'zapret2-luci-skipcache' /etc/crontabs/root"
mkdir /tmp/zapret2.d/pin.lock; date +%s > /tmp/zapret2.d/pin.lock/t
$PT $DG pin check > /tmp/pin.log 2>&1
check "working addresses: one round at a time - a second one says so and changes nothing" "grep -q 'a round already runs' /tmp/pin.log && [ -d /tmp/zapret2.d/pin.lock ]"
rm -rf /tmp/zapret2.d/pin.lock
for i in 1 2 3 4 5 6 7 8; do echo "10.9.8.$i multi.pin.test"; done >> /etc/hosts
( trap '' PIPE; env DIAG_PIN_PROBE=/tmp/pinprobe.sh DIAG_PIN_CALLS=$PCL $DG pin add multi.pin.test ) > /tmp/pin.log 2>&1
check "working addresses: a name with several addresses from the router - the first one is tried, nothing but the verdict in the log" "! grep -q 'write error' /tmp/pin.log && grep -q '^multi.pin.test|user|[0-9]*|-||10.9.8.1|' $PL"
sed -i '/ multi.pin.test$/d' /etc/hosts; $PT $DG pin del multi.pin.test >/dev/null 2>&1
$PT $DG pin del app.pin.test > /tmp/pin.log 2>&1
check "working addresses: a name removed - its pin goes, the others stay" "! grep -q '^app.pin.test|' $PL && ! grep -q 'app.pin.test' $PH && grep -qx '10.9.9.2 api.pin.test' $PH"
echo "$STUB_SILENT sil.pin.test" >> /etc/hosts
DIAG_YT_SVC='sil.pin.test|app' DIAG_NEUTRAL_SNI=at1.test DIAG_YT_TEST=/tmp/ytfx DIAG_CURL_OPT=-k DIAG_TMO=2 DIAG_PIN_CALLS=$PCL $DG youtube > /tmp/pin.log 2>&1
check "working addresses: the YouTube check notes nothing for them, says nothing of them" "! grep -q '^sil.pin.test|' $PL && ! grep -q 'working addresses' /tmp/pin.log && grep -q '### done' /tmp/pin.log"
$PT $DG pin del sil.pin.test >/dev/null 2>&1; $PT $DG pin del api.pin.test >/dev/null 2>&1
check "working addresses: the last name removed - no hosts file" "[ ! -f $PH ]"
$PT $DG pin off > /dev/null 2>&1; $PT $DG fix pin > /tmp/pinfix.log 2>&1
check "fix pin: working addresses switched on and a round run at once" "$PT $DG pin status | grep -qx 'pin|on' && grep -qx 'working addresses: on' /tmp/pinfix.log"
rm -rf $PD /tmp/pin.log /tmp/pin.good /tmp/pinprobe.sh $PL $PCL /tmp/zapret2.d/pin.new

echo '{"url":"https://rr2---sn-tsta-x1.googlevideo.com/videoplayback?expire=1&mn=sn-tsta-x1%2Csn-tstb&ms=au"}' > /tmp/ytfx/player
rm -f /tmp/zapret2.d/yt-isp
DIAG_NEUTRAL_SNI=at1.test DIAG_YT_TEST=/tmp/ytfx DIAG_CURL_OPT=-k DIAG_TMO=2 $DG precheck "at2.test,dpi.test,rr1---sn-tstb.googlevideo.com,nosuch.invalid,px.test,bad;name" youtube > /tmp/pre.log 2>&1; rc=$?
sed 's/^/    /' /tmp/pre.log
check "precheck: the control, then each domain - open, blocked by name, silent = filtered by address, no address, a proxy" "[ $rc = 0 ] && grep -qx '#prectl|ok|2|2' /tmp/pre.log && grep -qx '#pre|at2.test|$STUB_IP|2|2|3|0|3|open' /tmp/pre.log && grep -qx '#pre|dpi.test|$STUB_IP|0|2|3|0|3|name' /tmp/pre.log && grep -qx '#pre|rr1---sn-tstb.googlevideo.com|$STUB_SILENT|0|2|0|3|3|addr' /tmp/pre.log && grep -qx '#pre|nosuch.invalid||0|0|0|0|0|nodns' /tmp/pre.log && grep -qx '#pre|px.test|198.18.0.5|0|0|0|0|0|proxy' /tmp/pre.log && ! grep -q 'bad;name' /tmp/pre.log"
check "precheck youtube: the video servers it names - the provider's cache, the Google one silent under any name" "grep -qx '#pre-yt|rr1---sn-tsta-x1.googlevideo.com|$STUB_IP|isp|2|2|0|0|0|cache' /tmp/pre.log && grep -qx '#pre-yt|rr1---sn-tstb.googlevideo.com|$STUB_SILENT|google|0|2|0|3|3|addr' /tmp/pre.log && ! nft list tables | grep -q zapret2_diag_raw"
check "precheck youtube: every server of the provider's cache kept for the cache switch, also the ones not checked" "grep -q '^rr1---sn-tsta-x1.googlevideo.com ' /tmp/zapret2.d/yt-isp && grep -q '^rr3---sn-tsta-x1.googlevideo.com ' /tmp/zapret2.d/yt-isp && ! grep -q 'sn-tstb' /tmp/zapret2.d/yt-isp && ! grep -q '^#pre-yt|rr3---sn-tsta-x1' /tmp/pre.log"
DIAG_NEUTRAL_SNI=ctl.test DIAG_CURL_OPT=-k DIAG_TMO=2 $DG precheck "at2.test,dpi.test" > /tmp/pre2.log 2>&1
check "precheck: a control that fails = no class at all (nothing may be taken out of a run)" "grep -qx '#prectl|bad|ctl.test' /tmp/pre2.log && grep -qx '#pre|at2.test|$STUB_IP|0|0|0|0|0|-' /tmp/pre2.log && grep -qx '#pre|dpi.test|$STUB_IP|0|0|0|0|0|-' /tmp/pre2.log"

rm -rf /tmp/scfx; mkdir -p /tmp/scfx
echo '{"a":{"videoId":"aaaaaaaaaaa"},"b":{"videoId":"bbbbbbbbbbb"},"c":{"videoId":"ccccccccccc"},"d":{"videoId":"ddddddddddd"}}' > /tmp/scfx/next
for h in "$STUB_IP rr2---sn-tstc.googlevideo.com" "$STUB_HARD rr2---sn-tstd-x2.googlevideo.com" "$STUB_HARD rr2---sn-tste.googlevideo.com"; do
	grep -q " ${h#* }" /etc/hosts || echo "$h" >> /etc/hosts
done
SCT="env DIAG_YT_TEST=/tmp/scfx DIAG_CURL_OPT=-k DIAG_SC_WAIT=2 DIAG_NFQ_CHECK=true"
$DG skipcache off >/dev/null 2>&1; rm -f /tmp/zapret2.d/sc.last
echo '{"url":"https://rr2---sn-tstd-x2.googlevideo.com/videoplayback?expire=1&mn=sn-tstd-x2%2Csn-tstc&ms=au"}' > /tmp/scfx/player
check "measure: nothing while zapret2 is not running (every request would fail), the switch untouched" "env DIAG_YT_TEST=/tmp/scfx DIAG_NFQ_CHECK=false $DG skipcache measure switch check | grep -qx '#sc-skip|stopped' && $DG skipcache status | grep -qx 'sc|off' && [ ! -f /tmp/zapret2.d/sc.last ]"
$SCT $DG skipcache measure > /tmp/sca.log 2>&1
check "measure without switch: 4 videos, the cache and Google side by side, reported only" "grep -qx '#sc|0|4|4|4|off|off|check' /tmp/sca.log && [ \$(grep -c 'the provider.s cache (rr2---sn-tstd-x2.googlevideo.com) fail .* Google (rr2---sn-tstc) ok' /tmp/sca.log) = 4 ] && $DG skipcache status | grep -qx 'sc|off'"
$SCT $DG skipcache measure switch check > /tmp/sca.log 2>&1
sed 's/^/    /' /tmp/sca.log
check "measure switch: Google answered more often, nothing switched - the devices' modes decide; the Google server joins the switch's list" "grep -qx '#sc|0|4|4|4|off|off|check' /tmp/sca.log && $DG skipcache status | grep -qx 'sc|off' && grep -qx '${STUB_IP%.*}.0/24' /etc/zapret2-luci/skipcache.gnets && $DG skipcache status | grep -q '^last|[0-9]*|0|4|4|4|off|off|check\$'"
echo '{"url":"https://rr2---sn-tsta-x1.googlevideo.com/videoplayback?expire=1&mn=sn-tsta-x1%2Csn-tste&ms=au"}' > /tmp/scfx/player
$SCT $DG skipcache measure switch autotune > /tmp/sca.log 2>&1
check "measure: the cache answered more often than Google - reported with the label of the scan, nothing switched" "grep -qx '#sc|4|4|0|4|off|off|autotune' /tmp/sca.log && $DG skipcache status | grep -qx 'sc|off'"
echo '{"url":"https://rr2---sn-tstc.googlevideo.com/videoplayback?expire=1&mn=sn-tstc%2Csn-tsta-x1&ms=au"}' > /tmp/scfx/player
rm -f /etc/zapret2-luci/fastfail.modes
check "measure: no cache of the provider in front = nothing to compare, nothing switched" "$SCT $DG skipcache measure switch check | grep -qx '#sc-skip|nocache' && $DG skipcache status | grep -qx 'sc|off'"
check "measure: bad arguments refused; the old automatic mode and device list are not accepted" "! $DG skipcache measure bogus >/dev/null 2>&1 && ! $DG skipcache auto on >/dev/null 2>&1 && ! $DG skipcache devices all >/dev/null 2>&1"
mkdir -p /etc/zapret2-luci; echo 'watch|1|0|0|0|0|0' > /etc/zapret2-luci/skipcache.auto
echo "*/15 * * * * /usr/libexec/zapret2-luci/diag.sh skipcache tick >/dev/null 2>&1 # zapret2-luci-skipcache" >> /etc/crontabs/root
$LUCI/sync_config.sh >/dev/null 2>&1
check "the old automatic mode: its cron task and state are removed by a sync" "! grep -q 'skipcache tick.*zapret2-luci-skipcache' /etc/crontabs/root && [ ! -f /etc/zapret2-luci/skipcache.auto ]"
echo '{"url":"https://rr2---sn-tsta-x1.googlevideo.com/videoplayback?expire=1&mn=sn-tsta-x1%2Csn-tstb&ms=au"}' > /tmp/ytfx/player
DIAG_NFQ_CHECK=true DIAG_SC_WAIT=1 DIAG_YT_SVC='at2.test|thumbs' DIAG_NEUTRAL_SNI=at1.test DIAG_YT_TEST=/tmp/ytfx DIAG_CURL_OPT=-k DIAG_TMO=2 $DG youtube > /tmp/yt3.log 2>&1
grep -E 'yt-sc|^  [A-Za-z0-9_-]{11}:' /tmp/yt3.log | sed 's/^/    /'
check "YouTube check: the cache against Google on the same videos, the switch follows (the cache answered, Google did not = stays off)" "grep -qx '@info|yt-sc|-|2|2|0|2|off|off|check' /tmp/yt3.log && $DG skipcache status | grep -qx 'sc|off'"
$DG skipcache off >/dev/null 2>&1
rm -rf /tmp/scfx /tmp/sca.log /tmp/pre.log /tmp/pre2.log /tmp/yt3.log /tmp/zapret2.d/sc.last

PKS=$LUCI/podkop-kill.sh
rm -rf /tmp/pkd /tmp/pkh.txt /tmp/pkx.txt /tmp/zapret2-pkill.stat; mkdir -p /tmp/pkd; : > /tmp/pkcfg
cat > /tmp/pk.show <<'PKEOF'
podkop.settings=settings
podkop.settings.dns_type='udp'
podkop.main=section
podkop.main.connection_type='proxy'
podkop.main.proxy_string='vless://secret@example.org:443'
podkop.main.user_domain_list_type='dynamic'
podkop.main.user_domains='Kill.Test' '*.wild.test' 'not a name'
podkop.main.community_lists='google_ai' 'nosuch'
podkop.main.local_domain_lists='/tmp/pk.local'
podkop.ex=section
podkop.ex.connection_type='exclusion'
podkop.ex.user_domain_list_type='text'
PKEOF
cat > /tmp/pk-uci2.sh <<'PKEOF'
#!/bin/sh
case "$2" in
	show) cat /tmp/pk.show ;;
	get) [ "$3" = podkop.ex.user_domains_text ] && echo 'direct.test, other.test # a note' ;;
esac
PKEOF
chmod 755 /tmp/pk-uci2.sh
echo 'ai.test' > /tmp/pkd/c.google_ai; printf '%s\n' 'local.test' '# comment' '' > /tmp/pk.local
export PK_PODKOP=/tmp/pkcfg PK_UCI=/tmp/pk-uci2.sh PK_DIR=/tmp/pkd PK_HOSTS=/tmp/pkh.txt PK_EXCL=/tmp/pkx.txt PK_NONET=1
$PKS build > /tmp/pkb.log 2>&1
check "Podkop kill switch: the list is built from Podkop's sections - its own names, a community list, a local file; an exclusion section goes to the list of names left alone; what cannot be read is said" "[ \"\$(tr '\n' ' ' < /tmp/pkh.txt)\" = 'ai.test kill.test local.test wild.test ' ] && [ \"\$(tr '\n' ' ' < /tmp/pkx.txt)\" = 'direct.test other.test ' ] && grep -q 'could not be read: community list nosuch' /tmp/pkb.log && ! grep -rq secret /tmp/pkh.txt /tmp/pkb.log"
$LUCI/sync_config.sh -o /tmp/pk.cand > /dev/null 2>&1
check "kill switch: enabled by default with Podkop and names the sections" "grep -q podkop_kill /tmp/pk.cand && $PKS status | grep -qx 'kill|on' && $PKS status | grep -qx 'names|4|2' && $PKS status | grep -qx 'section|main|proxy' && $PKS status | grep -qx 'section|ex|exclusion'"
uci set zapret2.config.PODKOP_KILL=1; uci commit zapret2
$LUCI/sync_config.sh -o /tmp/pk.cand > /dev/null 2>&1
$LUCI/check-opt.sh -c /tmp/pk.cand > /tmp/pkc.log 2>&1; rcp=$?
tail -n 2 /tmp/pkc.log | sed 's/^/    /'
check "kill switch on: two profiles in front of every other one (TLS and QUIC, only packets marked as a device's, the list, the exclusions), its Lua loaded - and nfqws2 accepts the config" "tr -s ' ' < /tmp/pk.cand | grep -q -- '--lua-init=@/usr/libexec/zapret2-luci/pkill.lua --name=podkop_kill --filter-tcp=443 --filter-l7=tls --filter-mark=0x00800000/0x00800000 --hostlist=/tmp/pkh.txt --hostlist-exclude=/tmp/pkx.txt --payload=tls_client_hello --lua-desync=pk_kill:stat=/tmp/zapret2-pkill.stat --new --name=podkop_kill_quic --filter-udp=443 --filter-l7=quic' && [ $rcp = 0 ]"
PKO=$(sed -n 's/^NFQWS2_OPT="\(.*\)"$/\1/p' /tmp/pk.cand | ( . $LUCI/comfunc.sh; pk_opt_strip ))
check "kill switch: a config taken back into the settings loses the two profiles and the Lua line, nothing else" "! echo '$PKO' | grep -q 'podkop_kill\|pkill.lua' && echo '$PKO' | grep -q -- '--lua-desync='"
$LUCI/devices.sh apply > /tmp/pkdev.log 2>&1
check "kill switch: the packets of the devices to port 443 are marked for it (forward hook), the router's own are not" "nft list table inet zapret2_luci_dev 2>/dev/null | grep -q 'th dport 443 meta mark set meta mark | 0x00800000' && nft list table inet zapret2_luci_dev | grep -q 'hook forward' && nft list chain inet zapret2_luci_dev luci_pkrst | grep -q 'hook output priority -402' && nft list chain inet zapret2_luci_dev luci_pkrst | grep -q 'tcp sport 443.*meta mark set meta mark & 0x9fffffff'"
PK_HOLD_FG=1 $PKS hold on > /dev/null 2>&1; PH1=$(nft list table inet zapret2_luci_pkhold 2>/dev/null | grep -c 'dport 443.*reject')
$PKS hold off; PH2=$(nft list table inet zapret2_luci_pkhold 2>/dev/null | grep -c .)
check "kill switch while zapret2 restarts: new connections of the devices to port 443 are refused until nfqws2 is back (TCP reset, QUIC rejected), then the rule is gone" "[ '$PH1' = 2 ] && [ '$PH2' = 0 ]"
cp /tmp/pkh.txt /tmp/pkh.keep; PK_UCI=/bin/false $PKS build > /tmp/pkb2.log 2>&1
check "kill switch: settings of Podkop that cannot be read do not empty the list (the switch would take itself off)" "cmp -s /tmp/pkh.txt /tmp/pkh.keep && grep -q 'kept as it was' /tmp/pkb2.log"
rm -f /tmp/pkh.keep
pk_start()
{
	/opt/zapret2/nfq2/nfqws2 --qnum=41778 --fwmark=0x40000000 --lua-init=@/opt/zapret2/lua/zapret-lib.lua --lua-init=@/opt/zapret2/lua/zapret-antidpi.lua --lua-init=@/usr/libexec/zapret2-luci/pkill.lua \
		--name=podkop_kill --filter-tcp=443 --filter-l7=tls --filter-mark=0x00800000/0x00800000 --hostlist=/tmp/pkh.txt --hostlist-exclude=/tmp/pkx.txt --payload=tls_client_hello --lua-desync=pk_kill:stat=/tmp/zapret2-pkill.stat > /tmp/pkn.log 2>&1 &
	PKP=$!; sleep 1
	nft delete table inet zapret2_pktest 2>/dev/null
	nft -f - <<EOF
table inet zapret2_pktest {
	chain out { type filter hook output priority 0;
		ip daddr $STUB_IP tcp dport 443 meta mark and 0x40000000 == 0 ct original packets 1-8 meta mark set meta mark or $1 counter queue num 41778 bypass
	}
}
EOF
}
pk_start 0x00800000
t0=$(date +%s); curl -s -k -o /dev/null --max-time 8 --resolve kill.test:443:$STUB_IP https://kill.test/; rck=$?; t1=$(date +%s)
curl -s -k -o /dev/null --max-time 8 --resolve sub.wild.test:443:$STUB_IP https://sub.wild.test/; rcw=$?
curl -s -k -o /dev/null --max-time 8 --resolve pkopen.test:443:$STUB_IP https://pkopen.test/; rco=$?
curl -s -k -o /dev/null --max-time 8 --resolve direct.test:443:$STUB_IP https://direct.test/; rcd=$?
sleep 2; curl -s -k -o /dev/null --max-time 4 --resolve kill.test:443:$STUB_IP https://kill.test/
echo "    listed: rc=$rck after $((t1 - t0)) s, its subdomain rc=$rcw; not listed rc=$rco; stat: $(tr '\n' ' ' < /tmp/zapret2-pkill.stat 2>/dev/null)"
check "kill switch on real connections: a listed name and its subdomain are ended at once (a reset, not a wait for the time limit), a name that is not listed opens, counted by name" "kill -0 $PKP && [ $rck != 0 ] && [ $rck != 28 ] && [ $((t1 - t0)) -le 3 ] && [ $rcw != 0 ] && [ $rcw != 28 ] && [ $rco = 0 ] && [ $rcd = 0 ] && grep -qE '^[0-9]+ kill.test\$' /tmp/zapret2-pkill.stat && grep -qE '^1 sub.wild.test\$' /tmp/zapret2-pkill.stat && [ \"\$(head -n 1 /tmp/zapret2-pkill.stat | cut -d' ' -f1)\" -ge 3 ] && $PKS status | grep -q '^stopped|[3-9]|0\$' && $PKS status | grep -q '^name|kill.test|'"
kill $PKP 2>/dev/null; wait $PKP 2>/dev/null
pk_start 0x00000000
curl -s -k -o /dev/null --max-time 8 --resolve kill.test:443:$STUB_IP https://kill.test/; rcr=$?
check "kill switch: a connection without the device mark (the router's own, the proxy's) is not touched" "[ $rcr = 0 ]"
kill $PKP 2>/dev/null; wait $PKP 2>/dev/null; nft delete table inet zapret2_pktest 2>/dev/null
uci set zapret2.config.PODKOP_KILL=0; uci commit zapret2
$LUCI/sync_config.sh -o /tmp/pk.cand > /dev/null 2>&1; $LUCI/devices.sh apply > /dev/null 2>&1
check "kill switch off again: the config and the firewall are as before" "! grep -q 'podkop_kill\|pkill.lua' /tmp/pk.cand && ! nft list table inet zapret2_luci_dev 2>/dev/null | grep -q 0x00800000"
: > /tmp/pk.none; PK_PODKOP=/tmp/nosuch $PKS status > /tmp/pks.log 2>&1
check "kill switch: without Podkop the status says so (the page shows no switch)" "grep -qx 'podkop|none' /tmp/pks.log"
PKH_HAD=0; [ -f /etc/config/podkop ] && { PKH_HAD=1; cp /etc/config/podkop /tmp/podkop.keep; }
printf '%s\n' "config main 'main'" "	option connection_type 'proxy'" "	option user_domain_list_type 'text'" "	option user_domains_text 'routed.test" "lost.test # a note" "*.wild.test'" > /etc/config/podkop
rm -rf /tmp/pkdns; for d in fakeip.podkop.fyi routed.test lost.test wild.test; do mkdir -p /tmp/pkdns/127.0.0.1; done
echo 198.18.0.1 > /tmp/pkdns/127.0.0.1/fakeip.podkop.fyi; echo 198.18.0.9 > /tmp/pkdns/127.0.0.1/routed.test; echo 203.0.113.7 > /tmp/pkdns/127.0.0.1/lost.test; echo 198.18.0.10 > /tmp/pkdns/127.0.0.1/wild.test
PKF() { sh -c ". $LUCI/comfunc.sh; eval \"\$(sed -n '/^is_ipv4()/p;/^is_fakeip()/,/^}/p;/^resolve_plain()/,/^}/p;/^first()/p;/^H()/,/^}/p;/^podkop_user_names()/,/^}/p;/^health_podkop()/,/^}/p' $LUCI/diag.sh)\"; health_podkop"; }
PH1=$(DIAG_DNS_TEST=/tmp/pkdns DIAG_PK_PIDOF=true PKF)
echo 203.0.113.8 > /tmp/pkdns/127.0.0.1/fakeip.podkop.fyi; PH2=$(DIAG_DNS_TEST=/tmp/pkdns DIAG_PK_PIDOF=true PKF)
echo 198.18.0.1 > /tmp/pkdns/127.0.0.1/fakeip.podkop.fyi; PH3=$(DIAG_DNS_TEST=/tmp/pkdns DIAG_PK_PIDOF=false PKF)
echo 198.18.0.11 > /tmp/pkdns/127.0.0.1/lost.test; PH4=$(DIAG_DNS_TEST=/tmp/pkdns DIAG_PK_PIDOF=true PKF)
rm -f /etc/config/podkop; [ $PKH_HAD = 1 ] && mv /tmp/podkop.keep /etc/config/podkop; rm -rf /tmp/pkdns
echo "    a name of the hand-made list with its real address: '$PH1'; Podkop not answering DNS: '$PH2'; sing-box stopped: '$PH3'; all routed: '$PH4'"
check "health: a name of Podkop's own hand-made list that gets its real address while Podkop answers the DNS is named, with the restart of Podkop as the fix; nothing when Podkop does not run, does not answer the DNS, or routes every name" "[ '$PH1' = '@warn|podkop-list|podkop|lost.test|3' ] && [ -z '$PH2' ] && [ -z '$PH3' ] && [ -z '$PH4' ]"
printf '%s
' '#!/bin/sh' 'echo "$1" >> /tmp/pk.initd' > /tmp/pk-initd.sh; chmod 755 /tmp/pk-initd.sh; rm -f /tmp/pk.initd /tmp/pk.sum
export PK_SUM=/tmp/pk.sum PK_INITD=/tmp/pk-initd.sh PK_SETTLE=0
$PKS changed; N0=$(grep -c . /tmp/pk.initd 2>/dev/null); $PKS seed; $PKS changed; N1=$(grep -c . /tmp/pk.initd 2>/dev/null)
echo "podkop.settings.shutdown_correctly='0'" >> /tmp/pk.show; $PKS changed; N2=$(grep -c . /tmp/pk.initd 2>/dev/null)
echo "podkop.main.user_domains='new.test'" >> /tmp/pk.show; $PKS changed; N3=$(cat /tmp/pk.initd 2>/dev/null | tr '
' ' ')
check "a change of the settings of Podkop is noticed (not at the first look, not for its own shutdown flag) and Podkop is never restarted for it: it restarts itself, a second restart on top of that one leaves its hand-made list out" "[ '${N0:-0}' = 0 ] && [ '${N1:-0}' = 0 ] && [ '${N2:-0}' = 0 ] && [ -z '$N3' ] && [ ! -s /tmp/pk.initd ]"
check "the service that applies a committed change also watches the config of Podkop and takes its first look at the start" "grep -q 'procd_add_reload_trigger zapret2 podkop' /etc/init.d/zapret2-luci && grep -q 'podkop-kill.sh changed' /etc/init.d/zapret2-luci && grep -q 'podkop-kill.sh seed' /etc/init.d/zapret2-luci"
unset PK_SUM PK_INITD PK_SETTLE; rm -f /tmp/pk.initd /tmp/pk.sum /tmp/pk-initd.sh
uci -q delete zapret2.config.PODKOP_KILL; uci commit zapret2
unset PK_PODKOP PK_UCI PK_DIR PK_HOSTS PK_EXCL PK_NONET
rm -rf /tmp/pkd /tmp/pkh.txt /tmp/pkx.txt /tmp/pk.show /tmp/pk-uci2.sh /tmp/pk.local /tmp/pk.cand /tmp/pkcfg /tmp/zapret2-pkill.stat /tmp/pk.none

PSS=$LUCI/podkop-srv.sh; rm -rf /tmp/psd; mkdir -p /tmp/psd
cat > /tmp/ps.show <<'PSEOF'
podkop.settings=settings
podkop.main=section
podkop.main.connection_type='proxy'
podkop.main.proxy_string='vless://uuid-secret@srv.example.net:443?security=reality&sni=www.microsoft.com#name'
podkop.main.urltest_proxy_links='trojan://pw@10.20.30.40:8443#b' 'ss://YWVz@[::1]:8388#v6' 'vless://x@fake.example.net:443'
PSEOF
printf '%s\n' '#!/bin/sh' '[ "$2" = show ] && cat /tmp/ps.show' > /tmp/ps-uci.sh; chmod 755 /tmp/ps-uci.sh
echo 10.20.30.41 > /tmp/psd/srv.example.net; echo 198.18.0.9 > /tmp/psd/fake.example.net
: > /tmp/pscfg
export PK_PODKOP=/tmp/pscfg PK_UCI=/tmp/ps-uci.sh PS_DNS=/tmp/psd
$PSS apply > /dev/null 2>&1
PT1=$(nft -y list table inet zapret2_luci_pksrv 2>/dev/null | tr -s ' \t\n' ' '); PSV=$($PSS status | tr '\n' ' ')
check "zapret2 leaves Podkop's own server alone: its addresses from Podkop's settings (a name resolved, an address as it is, no IPv6 literal, never a fake address), the router's packets to them carry the desync mark (output hook) so zapret2 skips them, a refresh every 10 minutes" "echo '$PT1' | grep -q '10.20.30.40, 10.20.30.41 }' && ! echo '$PT1' | grep -q '198.18' && echo '$PT1' | grep -qE 'hook output priority -148;' && echo '$PT1' | grep -q 'meta mark set meta mark | 0x40000000' && echo '$PSV' | grep -q 'active|1 servers|2' && grep -q 'podkop-srv.sh refresh.*zapret2-luci-pksrv' /etc/crontabs/root"
rm -f /tmp/psd/srv.example.net; PS_DNS=/tmp/psd $PSS refresh; PT2=$(nft list set inet zapret2_luci_pksrv srv4 2>/dev/null | grep -c 10.20.30.41)
check "Podkop's own server: a name that cannot be resolved right now does not take the rule away (refresh keeps it), a change of the addresses rebuilds it" "[ '$PT2' = 1 ] || nft list set inet zapret2_luci_pksrv srv4 | grep -q 10.20.30.40"
PK_PODKOP=/tmp/nosuch $PSS apply > /dev/null 2>&1
check "Podkop's own server: without Podkop no table and no cron line" "! nft list table inet zapret2_luci_pksrv >/dev/null 2>&1 && ! grep -q zapret2-luci-pksrv /etc/crontabs/root"
unset PK_PODKOP PK_UCI PS_DNS
rm -rf /tmp/psd /tmp/ps.show /tmp/ps-uci.sh /tmp/pscfg

FFD=/tmp/ffw; rm -rf $FFD /tmp/ffw.stat; mkdir -p $FFD; chmod 755 $FFD
cp /usr/share/zapret2-luci/fastfail.lua $FFD/; chmod 644 $FFD/fastfail.lua
ff_start()
{
	/opt/zapret2/nfq2/nfqws2 --qnum=41777 --fwmark=0x40000000 --reasm-disable --lua-init=@/opt/zapret2/lua/zapret-lib.lua --lua-init=@/opt/zapret2/lua/zapret-antidpi.lua --lua-init=@$FFD/fastfail.lua \
		--filter-tcp=443 --in-range=a --out-range=a --payload=all --lua-desync=ff_watch:t=1500:stat=/tmp/ffw.stat$2 > $FFD/nfq.log 2>&1 &
	FFP=$!; sleep 1
	nft delete table inet zapret2_fftest 2>/dev/null
	nft -f - <<EOF
table inet zapret2_fftest {
	chain in { type filter hook input priority 0;
		ip saddr { $STUB_IP, $STUB_SILENT } tcp sport 443 meta mark and 0x40000000 == 0 ct reply packets $1 counter queue num 41777 bypass
	}
}
EOF
}
ff_start 1-12
check "fastfail: nfqws2 starts with the watcher (its Lua file read after the privileges are dropped)" "kill -0 $FFP"
t0=$(date +%s); curl -s -k -o /dev/null --max-time 8 --resolve ffsilent.test:443:$STUB_SILENT https://ffsilent.test/; rcs=$?; t1=$(date +%s)
curl -s -k -o /dev/null --max-time 8 --resolve ffok.test:443:$STUB_IP https://ffok.test/; rco=$?
sleep 1; echo "    silent: curl rc=$rcs after $((t1 - t0)) s; answering: rc=$rco; counters: $(cat /tmp/ffw.stat 2>/dev/null)"
check "fastfail: a ClientHello acknowledged and never answered ends for the client in about 1.5 s, not at its time limit" "[ $rcs != 0 ] && [ $rcs != 28 ] && [ $((t1 - t0)) -le 3 ]"
check "fastfail: a handshake that is answered is left alone; the counters say answered 1, ended 1, 2 connections followed" "[ $rco = 0 ] && cat /tmp/ffw.stat | grep -qE '^[12] 1 1 0 2 2 0\$'"
check "fastfail: the devices' own packets never reach it (only the servers' are queued)" "! nft list table inet zapret2_fftest | grep -q 'dport 443'"
kill $FFP 2>/dev/null; wait $FFP 2>/dev/null
rm -f /tmp/ffw.stat; ff_start 1-12 :cutmax=2
for i in 1 2; do curl -s -k -o /dev/null --max-time 8 --resolve ffsilent.test:443:$STUB_SILENT https://ffsilent.test/; done
t0=$(date +%s); curl -s -k -o /dev/null --max-time 5 --resolve ffsilent.test:443:$STUB_SILENT https://ffsilent.test/; rcc=$?; t1=$(date +%s)
sleep 1; echo "    measured: the third silent one curl rc=$rcc after $((t1 - t0)) s; counters: $(cat /tmp/ffw.stat 2>/dev/null)"
check "fastfail measures itself: after the set number of ended handshakes with no repeat that got an answer it stops ending them (the next one waits its time out), the counters say so" "[ $rcc = 28 ] && [ $((t1 - t0)) -ge 4 ] && grep -qE '^[0-9]+ 0 2 0 3 3 1\$' /tmp/ffw.stat"
kill $FFP 2>/dev/null; wait $FFP 2>/dev/null
rm -f /tmp/ffw.stat; ff_start 1-1
for i in 1 2 3; do curl -s -k -o /dev/null --max-time 8 --resolve ffsilent.test:443:$STUB_SILENT https://ffsilent.test/; done
sleep 2; echo "    blind: counters $(cat /tmp/ffw.stat 2>/dev/null)"
check "fastfail: when it sees only the start of connections it resets nothing (3 silent servers waited their time out)" "cat /tmp/ffw.stat | grep -qE '^0 0 0 0 3 0 0\$'"
mkdir -p /opt/zapret2/init.d/openwrt/custom.d; cp /usr/share/zapret2-luci/fastfail.custom /opt/zapret2/init.d/openwrt/custom.d/50-luci-fastfail
printf '0 0 0 0 12 0 0\n' > /tmp/zapret2-fastfail.stat
check "fastfail: blind (12 starts, no later packet) is reported by the status" "$DG fastfail status | grep -qx 'blind|1'"
printf '3 2 1 0 12 5 0\n' > /tmp/zapret2-fastfail.stat
check "fastfail: not blind when later packets are seen" "! $DG fastfail status | grep -q '^blind'"
rm -f /opt/zapret2/init.d/openwrt/custom.d/50-luci-fastfail /tmp/zapret2-fastfail.stat
ffw_start()
{
	kill $FFP 2>/dev/null; wait $FFP 2>/dev/null
	rm -f /tmp/ffw.stat /tmp/ffw.win /tmp/ffw.ab
	/opt/zapret2/nfq2/nfqws2 --qnum=41777 --fwmark=0x40000000 --reasm-disable --lua-init=@/opt/zapret2/lua/zapret-lib.lua --lua-init=@/opt/zapret2/lua/zapret-antidpi.lua --lua-init=@$FFD/fastfail.lua \
		--filter-tcp=443 --in-range=a --out-range=a --payload=all --lua-desync=ff_watch:t=1500:stat=/tmp/ffw.stat:win=2:ab=4:wfile=/tmp/ffw.win:abstat=/tmp/ffw.ab > $FFD/nfq.log 2>&1 &
	FFP=$!; sleep 1
	nft delete table inet zapret2_fftest 2>/dev/null
	nft -f - <<EOF
table inet zapret2_fftest {
	chain in { type filter hook input priority 0;
		ip saddr { $STUB_IP, $STUB_SILENT } tcp sport 443 meta mark and 0x40000000 == 0 ct reply packets 1-12 queue num 41777 bypass
	}
	chain out { type filter hook output priority 0;
		ip daddr { $STUB_IP, $STUB_SILENT } tcp dport 443 meta mark and 0x40000000 == 0 ct original packets 1-6 queue num 41777 bypass
	}
	chain after { type filter hook output priority 100;
		ip daddr { $STUB_IP, $STUB_SILENT } tcp dport 443 tcp flags & (syn | ack) == syn tcp window 2 tcp option window missing counter comment "small"
		ip daddr { $STUB_IP, $STUB_SILENT } tcp dport 443 tcp flags & (syn | ack) == syn tcp option window exists counter comment "scaled"
	}
}
EOF
}
ffw_cnt() { nft list chain inet zapret2_fftest after | awk -v C="\"$1\"" '$0 ~ C { for (i = 1; i <= NF; i++) if ($i == "packets") print $(i + 1) }'; }
ffw_curl() { curl -s -k -o /dev/null --max-time 6 --resolve "ffw.test:443:$1" https://ffw.test/; echo $?; }
ffw_start
r1=$(ffw_curl $STUB_IP); r2=$(ffw_curl $STUB_SILENT); r3=$(ffw_curl $STUB_IP); r4=$(ffw_curl $STUB_SILENT); sleep 2; r5=$(ffw_curl $STUB_IP)
echo "    small window, test on: rc $r1 $r2 $r3 $r4 $r5; SYNs small $(ffw_cnt small) scaled $(ffw_cnt scaled); verdict '$(cat /tmp/ffw.win 2>/dev/null)'; A/B '$(cat /tmp/ffw.ab 2>/dev/null)'"
kill -0 $FFP 2>/dev/null || { echo "    nfqws2 is gone, its log:"; tail -n 15 $FFD/nfq.log | sed 's/^/      /'; }
grep -i 'error\|lua' $FFD/nfq.log | head -n 5 | sed 's/^/    nfq: /'
check "fastfail small window: nfqws2 starts with it, a connection with it completes its handshake (no window scaling, 2-byte window)" "kill -0 $FFP && [ $r1 = 0 ] && [ $r3 = 0 ]"
check "fastfail small window: the arms alternate - SYNs with it leave without the scale option and with window 2, the others unchanged" "[ \"\$(ffw_cnt small)\" = 3 ] && [ \"\$(ffw_cnt scaled)\" = 2 ]"
check "fastfail small window: answered more often with it (2 of 2 against 0 of 2) = on, written with its numbers; the next connection gets it" "[ \"\$(cat /tmp/ffw.win)\" = 'on 2 2 0 2' ] && [ $r5 = 0 ] && grep -q ' on\$' /tmp/ffw.ab"
kill $FFP 2>/dev/null; wait $FFP 2>/dev/null
ffw_start
for h in 1 2 3 4; do ffw_curl $STUB_IP >/dev/null; done; sleep 1; r5=$(ffw_curl $STUB_IP)
echo "    small window, no gain: SYNs small $(ffw_cnt small) scaled $(ffw_cnt scaled); verdict '$(cat /tmp/ffw.win 2>/dev/null)'"
check "fastfail small window: no better with it (2 of 2 both) = off; the next connection leaves unchanged" "[ \"\$(cat /tmp/ffw.win)\" = 'off 2 2 2 2' ] && [ \"\$(ffw_cnt small)\" = 2 ] && [ \"\$(ffw_cnt scaled)\" = 3 ]"
kill $FFP 2>/dev/null; wait $FFP 2>/dev/null; nft delete table inet zapret2_fftest 2>/dev/null
ffs_start()
{
	kill $FFP 2>/dev/null; wait $FFP 2>/dev/null
	rm -f /tmp/ffw.stat /tmp/ffw.syn
	/opt/zapret2/nfq2/nfqws2 --qnum=41777 --fwmark=0x40000000 --reasm-disable --lua-init=@/opt/zapret2/lua/zapret-lib.lua --lua-init=@/opt/zapret2/lua/zapret-antidpi.lua --lua-init=@$FFD/fastfail.lua \
		--filter-tcp=443 --in-range=a --out-range=a --payload=all --lua-desync=ff_watch:t=1500:stat=/tmp/ffw.stat$1 > $FFD/nfq.log 2>&1 &
	FFP=$!; sleep 1
	nft delete table inet zapret2_fftest 2>/dev/null
	nft -f - <<EOF
table inet zapret2_fftest {
	chain in { type filter hook input priority 0;
		ip daddr 127.0.0.9 tcp dport 443 drop
		ip saddr { $STUB_IP, 127.0.0.9 } tcp sport 443 meta mark and 0x40000000 == 0 ct reply packets 1-12 queue num 41777 bypass
	}
	chain out { type filter hook output priority 0;
		ip daddr { $STUB_IP, 127.0.0.9 } tcp dport 443 meta mark and 0x40000000 == 0 ct original packets 1-6 queue num 41777 bypass
	}
}
EOF
}
ffs_curl() { curl -s -k -o /dev/null --max-time 5 -w '%{exitcode} %{time_total}' --resolve "ffw.test:443:$1" https://ffw.test/ | awk '{ printf "%d %d", $1, $2 * 1000 }'; }
ffs_start ":syn=300:synnets=127.0.0.9:synf=/tmp/ffw.syn"
for h in 1 2 3; do ffs_curl $STUB_IP >/dev/null; done
sd=$(ffs_curl 127.0.0.9); so=$(ffs_curl $STUB_IP)
echo "    silent SYN with the quick end: rc and ms '$sd'; a server that answers '$so'; stat '$(cat /tmp/ffw.syn 2>/dev/null)'"
check "quick end of a silent connection: a SYN to a filtered server that gets no answer is refused for the device after 0.3 s (connection refused within 1.5 s, not a 5 s wait); data on the next connection is counted as recovered" "[ \"${sd%% *}\" = 7 ] && [ \"${sd##* }\" -lt 1500 ] && grep -q '^1 1 0' /tmp/ffw.syn"
check "quick end of a silent connection: a server that answers its SYN is not touched" "[ \"${so%% *}\" = 0 ]"
ffs_start ":syn=300:synnets=10.99.0.0/24:synf=/tmp/ffw.syn"
for h in 1 2 3; do ffs_curl $STUB_IP >/dev/null; done
sd=$(ffs_curl 127.0.0.9)
check "quick end of a silent connection: only the listed networks - a silent server outside them waits as before" "[ \"${sd%% *}\" = 28 ] && [ ! -s /tmp/ffw.syn ]"
kill $FFP 2>/dev/null; wait $FFP 2>/dev/null; nft delete table inet zapret2_fftest 2>/dev/null; rm -f /tmp/ffw.syn
[ -f /etc/zapret2-luci/fastfail.nets ] && cp /etc/zapret2-luci/fastfail.nets /tmp/ffn.keep3; echo '74.125.104.0/24' > /etc/zapret2-luci/fastfail.nets
ffs_out() { ( alloc_dnum() { eval $1=1; }; alloc_qnum() { eval $1=200; }; do_nfqws() { echo "daemon $3"; }; . /usr/share/zapret2-luci/fastfail.custom; zapret_custom_daemons 1 ) 2>/dev/null; }
rm -f /etc/zapret2-luci/fastfail.synon
check "quick end of a silent connection: off by default - the watcher starts without it, the status says off" "! ffs_out | grep -q 'syn=' && $DG fastfail status | grep -qx 'synsw|off'"
$DG fastfail syn on >/dev/null 2>&1
check "quick end of a silent connection: switched on - the watcher gets 0.35 s and the filtered networks, the status says on; a wrong value is refused" "ffs_out | grep -q ':syn=350:synnets=74.125.104.0/24' && $DG fastfail status | grep -qx 'synsw|on' && ! $DG fastfail syn maybe >/dev/null 2>&1"
$DG fastfail syn off >/dev/null 2>&1
if [ -f /tmp/ffn.keep3 ]; then mv /tmp/ffn.keep3 /etc/zapret2-luci/fastfail.nets; else rm -f /etc/zapret2-luci/fastfail.nets; fi
rm -f /tmp/ffw.stat /tmp/ffw.ws /tmp/ffw.wsab
/opt/zapret2/nfq2/nfqws2 --qnum=41777 --fwmark=0x40000000 --reasm-disable --lua-init=@/opt/zapret2/lua/zapret-lib.lua --lua-init=@/opt/zapret2/lua/zapret-antidpi.lua --lua-init=@$FFD/fastfail.lua \
	--filter-tcp=443 --in-range=a --out-range=a --payload=all --lua-desync=ff_watch:t=1500:stat=/tmp/ffw.stat:win=2:wv=on:ws=1:wsn=1:wsf=/tmp/ffw.ws:wsab=/tmp/ffw.wsab --lua-desync=ff_window:wsize=2:scale=6 > $FFD/nfq.log 2>&1 &
FFP=$!; sleep 1
nft delete table inet zapret2_fftest 2>/dev/null
nft -f - <<EON
table inet zapret2_fftest {
	chain in { type filter hook input priority 0;
		ip saddr $STUB_IP tcp sport 443 meta mark and 0x40000000 == 0 ct reply packets 1-12 queue num 41777 bypass
	}
	chain out { type filter hook output priority 0;
		ip daddr $STUB_IP tcp dport 443 meta mark and 0x40000000 == 0 ct original packets 1-6 queue num 41777 bypass
		ip daddr $STUB_IP tcp dport 443 meta mark and 0x40000000 == 0 ct original packets gt 6 queue num 41777 bypass
	}
	chain after { type filter hook output priority 100;
		ip daddr $STUB_IP tcp dport 443 tcp flags & (syn | ack) == syn tcp window 2 tcp option window count 6 counter comment "s1"
		ip daddr $STUB_IP tcp dport 443 tcp flags & (syn | ack) == syn tcp window 2 tcp option window missing counter comment "small"
		ip daddr $STUB_IP tcp sport 47001 tcp dport 443 tcp flags & syn == 0 tcp window > 500 counter comment "fixed"
		ip daddr $STUB_IP tcp sport 47002 tcp dport 443 tcp flags & syn == 0 tcp window 3-500 counter comment "plain"
	}
}
EON
ws_get() { curl -s -k -o /dev/null --local-port $1 --max-time 10 --resolve "at1.test:443:$STUB_IP" -w '%{size_download}' https://at1.test/big; echo " $?"; }
g1=$(ws_get 47001); g2=$(ws_get 47002)
for i in $(seq 1 35); do [ -s /tmp/ffw.ws ] && break; sleep 1; done
echo "    scale 6: downloads '$g1' '$g2'; SYNs s1 $(ffw_cnt s1) small $(ffw_cnt small); windows rewritten $(ffw_cnt fixed), plain $(ffw_cnt plain); verdict '$(cat /tmp/ffw.ws 2>/dev/null)'; A/B '$(cat /tmp/ffw.wsab 2>/dev/null)'"
grep -i 'error\|lua' $FFD/nfq.log | head -n 5 | sed 's/^/    nfq: /'
check "small window with scaling: the 1st connection's SYN keeps the scale option with a shift of 6 and window 2, the 2nd uses the same scale; both download the whole 512 KB" "kill -0 $FFP && [ \"$g1\" = '524288 0' ] && [ \"$g2\" = '524288 0' ] && [ \"\$(ffw_cnt s1)\" = 2 ] && [ \"\$(ffw_cnt small)\" = 0 ]"
check "small window with scaling: after the server's answer wssize_fixer restores the advertised window while wssize keeps the original value" "[ \"\$(ffw_cnt fixed)\" -gt 5 ] && [ \"\$(ffw_cnt plain)\" -gt 5 ]"
# The final FIN can arrive outside the observation window. Only the quiet
# counter of each arm can then be 1, with no more payload in either arm.
check "small window with scaling: equal 512 KiB downloads select off, with no late data or gaps" "grep -qE '^off 1 1 1 1 51[2-9] 1 51[2-9] 1( 0 0 0 [01] 0){2}\$' /tmp/ffw.ws"
kill $FFP 2>/dev/null; wait $FFP 2>/dev/null; nft delete table inet zapret2_fftest 2>/dev/null
rm -f /tmp/ffw.ws /tmp/ffw.wsab
FFCT=/opt/zapret2/init.d/openwrt/custom.d/50-luci-fastfail; FFW=/etc/zapret2-luci/fastfail.win
mkdir -p $(dirname $FFCT); rm -f $FFW /tmp/zapret2-fastfail.win /tmp/zapret2-fastfail.ab
ffc_out() { ( alloc_dnum() { eval $1=1; }; alloc_qnum() { eval $1=200; }; do_nfqws() { echo "daemon $3"; }
	nft_del_chain() { :; }; nft_add_chain() { :; }; nft_add_rule() { echo "rule $*"; }
	. /usr/share/zapret2-luci/fastfail.custom; zapret_custom_daemons 1; zapret_custom_firewall_nft ) 2>/dev/null; }
echo '74.125.104.0/24' > /tmp/ffn.test; [ -f /etc/zapret2-luci/fastfail.nets ] && cp /etc/zapret2-luci/fastfail.nets /tmp/ffn.keep2
cp /tmp/ffn.test /etc/zapret2-luci/fastfail.nets
rm -f /etc/zapret2-luci/fastfail.winon /etc/zapret2-luci/fastfail.winoff
ffc_out > /tmp/ffc.log
check "small window off by default: no switch file = the watcher starts without it, the status says off" "grep -q 'ff_watch:t=1500:.*:scaleonly=1:ws=' /tmp/ffc.log && ! grep -q ':ab=' /tmp/ffc.log && $DG fastfail status | grep -qx 'winsw|off'"
$DG fastfail win on >/dev/null 2>&1
ffc_out > /tmp/ffc.log
check "TCP scaling off preserves the independent small window and watcher" "$DG fastfail method off && $DG fastfail status | grep -qx 'method|off' && ffc_out > /tmp/ffc-off.log && grep -q 'ff_watch:t=1500:win=2:ab=40' /tmp/ffc-off.log && ! grep -Eq ':ws=|ff_window' /tmp/ffc-off.log"
check "TCP window auto restores testing" "$DG fastfail method auto && ffc_out > /tmp/ffc.log"
check "fastfail small window: no verdict yet - the Lua tests it on 40 connections, the devices' first packets are queued" "grep -q 'ff_watch:t=1500:win=2:ab=40:winnets=74.125.104.0/24\$' /tmp/ffc.log && grep -q 'rule .*tcp dport 443 .*ct original packets 1-6 queue' /tmp/ffc.log"
echo 'off 9 20 10 20' > /tmp/zapret2-fastfail.win
cp /usr/share/zapret2-luci/fastfail.custom $FFCT
$DG fastfail mode others on >/dev/null 2>&1; $DG tick > /tmp/fft.log 2>&1
ffc_out > /tmp/ffc.log
check "fastfail small window: the tick keeps the verdict 'off'; the status shows it with its numbers; then only independent TCP scaling" "[ \"\$(cat $FFW)\" = 'off 9 20 10 20' ] && $DG fastfail status | grep -qx 'win|off|9|20|10|20' && grep -q 'ff_watch:t=1500:.*:scaleonly=1:ws=' /tmp/ffc.log && ! grep -q ':ab=' /tmp/ffc.log"
echo 'on 9 10 4 10' > /tmp/zapret2-fastfail.win; $DG tick > /tmp/fft.log 2>&1; ffc_out > /tmp/ffc.log
check "fastfail small window: a verdict 'on' - for every connection, no test" "grep -q 'ff_watch:t=1500:win=2:wv=on:winnets=74.125.104.0/24:ws=1:wsn=10 --lua-desync=ff_window:wsize=2:scale=6\$' /tmp/ffc.log && grep -q 'ct original packets 1-6' /tmp/ffc.log"
rm -f /etc/zapret2-luci/fastfail.ws109 /etc/zapret2-luci/fastfail.wsoff /tmp/zapret2-fastfail.ws /tmp/zapret2-fastfail.wsab
uci set firewall.@defaults[0].flow_offloading=0; uci commit firewall
ffc_out > /tmp/ffc.log
check "window scaling: no verdict yet = tested on 10 video connections each way; the rest of the client's packets to the filtered nets queued" "grep -q 'ff_watch:t=1500:win=2:wv=on:winnets=74.125.104.0/24:ws=1:wsn=10 --lua-desync=ff_window:wsize=2:scale=6\$' /tmp/ffc.log && grep -q 'rule .*ip daddr { 74.125.104.0/24 } ct original packets gt 6 queue' /tmp/ffc.log && $DG fastfail status | grep -qx 'wssw|on'"
echo 'on 9 10 8 10 2100 10 900 10' > /tmp/zapret2-fastfail.ws; $DG tick > /tmp/fft.log 2>&1; ffc_out > /tmp/ffc.log
check "window scaling: the tick keeps the verdict 'on' with its numbers; then for every connection" "[ \"\$(cat /etc/zapret2-luci/fastfail.ws109)\" = 'on 9 10 8 10 2100 10 900 10' ] && grep -q ':ws=on --lua-desync=ff_window:wsize=2:scale=6\$' /tmp/ffc.log && $DG fastfail status | grep -qx 'ws|on|9|10|8|10|2100|10|900|10'"
echo 'off 9 10 9 10 700 10 690 10' > /etc/zapret2-luci/fastfail.ws109; ffc_out > /tmp/ffc.log
check "window scaling: a verdict 'off' = stock wssize and no rule for the rest of the packets" "grep -q 'winnets=74.125.104.0/24:ws=plain --lua-desync=ff_window:wsize=2:scale=6\$' /tmp/ffc.log && ! grep -q 'packets gt 6' /tmp/ffc.log"
uci set firewall.@defaults[0].flow_offloading=1; uci commit firewall; ffc_out > /tmp/ffc.log
check "window scaling: not used with flow offloading in the firewall (the router would not see every packet), the status says why" "! grep -q ':ws=' /tmp/ffc.log && $DG fastfail status | grep -qx 'wssw|offload'"
uci set firewall.@defaults[0].flow_offloading=0; uci commit firewall
echo 'on 1 1 1 1 9 1 9 1' > /etc/zapret2-luci/fastfail.ws109; echo x > /tmp/zapret2-fastfail.wsab
rm -f $FFCT; $DG fastfail wintest > /tmp/ff.log 2>&1
check "fastfail small window: test it again - scaling verdict and samples preserved" "[ ! -f $FFW ] && [ ! -f /tmp/zapret2-fastfail.win ] && [ -s /etc/zapret2-luci/fastfail.ws109 ] && [ -s /tmp/zapret2-fastfail.wsab ] && $DG fastfail status | grep -qx 'win|test|0|0|0|0' && ! $DG fastfail scale off >/dev/null 2>&1"
rm -f /etc/zapret2-luci/fastfail.ws109 /tmp/zapret2-fastfail.wsab /tmp/zapret2-fastfail.ws
echo 'on 9 10 4 10' > $FFW
$DG fastfail win off > /tmp/ff.log 2>&1; rc=$?; ffc_out > /tmp/ffc.log
check "small window switched off by hand: the watcher starts without it although the verdict is 'on'; the status says so" "[ $rc = 0 ] && [ ! -f /etc/zapret2-luci/fastfail.winon ] && grep -q 'ff_watch:t=1500:.*:scaleonly=1:ws=' /tmp/ffc.log && ! grep -q ':ab=' /tmp/ffc.log && $DG fastfail status | grep -qx 'winsw|off'"
check "manual fixer still runs without the small window" "$DG fastfail method wssize_fixer && ffc_out | grep -q ':ws=on --lua-desync=ff_window'"
check "independent rate monitoring without any window rewrite" "$DG fastfail method off && $DG fastfail rate on && ffc_out > /tmp/rate-on.log && grep -q ':rate=on:ratenets=' /tmp/rate-on.log && grep -q 'packets gt 6' /tmp/rate-on.log && ! grep -q ':win=' /tmp/rate-on.log"
check "rate off stops extra queueing, invalid mode rejected" "$DG fastfail rate off && ! ffc_out | grep -q 'packets gt 6' && ! $DG fastfail rate wrong && $DG fastfail rate auto && $DG fastfail method auto"
$DG fastfail win on > /tmp/ff.log 2>&1; rc=$?; ffc_out > /tmp/ffc.log
check "small window switched on again: its verdict 'on' in force again; a value nobody knows refused" "[ $rc = 0 ] && [ -f /etc/zapret2-luci/fastfail.winon ] && grep -q 'ff_watch:t=1500:win=2:wv=on:winnets=74.125.104.0/24:ws=1:wsn=10 --lua-desync=ff_window:wsize=2:scale=6\$' /tmp/ffc.log && $DG fastfail status | grep -qx 'winsw|on' && ! $DG fastfail win maybe >/dev/null 2>&1"
rm -f $FFW /etc/zapret2-luci/fastfail.winon
$DG fastfail mode others off >/dev/null 2>&1
nft delete table inet zapret2_luci_pairs 2>/dev/null; rm -f /tmp/zapret2.d/pairs.sig
nft -f - <<'PMT'
table inet zapret2_pmtest {
	chain luci_pmt {
		type filter hook input priority 0; policy accept;
		ip daddr 127.0.0.9 tcp dport 443 drop
	}
}
PMT
DIAG_PM_NETS=127.0.0.0/24 $DG pairs status >/dev/null 2>&1
curl -sk -o /dev/null -m 3 --local-port 45011 https://127.0.0.1/ 2>/dev/null
curl -sk -o /dev/null -m 3 --connect-timeout 3 --local-port 45012 https://127.0.0.9/ 2>/dev/null
DIAG_PM_NETS=127.0.0.0/24 $DG pairs status > /tmp/pm.log 2>&1; DIAG_PM_NETS=127.0.0.0/24 $DG pairs list >> /tmp/pm.log 2>&1
sed 's/^/    /' /tmp/pm.log
check "pairs: real connections to the filtered servers are counted by (source port, server): one answered, one that got no answer to its SYNs" "grep -Eq '^pairs\|[0-9]+\|2\|1\|1\|0\|' /tmp/pm.log && grep -q '^syn 45012.127.0.0.9 [2-9]' /tmp/pm.log && grep -q '^ans 45011.127.0.0.1 [1-9]' /tmp/pm.log && ! grep -q '^ans 45012' /tmp/pm.log"
check "pairs: the table only counts (no verdict in it), the watcher's status carries the line" "! nft list table inet zapret2_luci_pairs | grep -Eq 'drop|reject|queue|dnat|snat|masquerade|redirect' && $DG fastfail status | grep -q '^pairs|' && DIAG_PM_NETS=127.0.0.0/24 $DG pairs status | grep -q '^pairs|'"
DIAG_PM_NETS=127.0.0.0/24 $DG pairs status >/dev/null 2>&1; curl -sk -o /dev/null -m 3 --local-port 45013 https://127.0.0.1/ 2>/dev/null
check "pairs: a second run keeps the table and what it counted" "DIAG_PM_NETS=127.0.0.0/24 $DG pairs status | grep -Eq '^pairs\|[0-9]+\|3\|2\|1\|'"
$DG pairs clean
check "pairs: clean removes the table" "! nft list table inet zapret2_luci_pairs >/dev/null 2>&1 && [ ! -f /tmp/zapret2.d/pairs.sig ]"
nft delete table inet zapret2_pmtest 2>/dev/null; rm -f /tmp/pm.log
if [ -f /tmp/ffn.keep2 ]; then mv /tmp/ffn.keep2 /etc/zapret2-luci/fastfail.nets; else rm -f /etc/zapret2-luci/fastfail.nets; fi
rm -f /tmp/ffc.log /tmp/ffn.test /tmp/ffw.win /tmp/ffw.ab /tmp/fft.log
kill $FFP 2>/dev/null; nft delete table inet zapret2_fftest 2>/dev/null; rm -rf $FFD /tmp/ffw.stat
GVD=/tmp/gvnd; rm -rf $GVD /tmp/gvn.calls /tmp/gvn.hosts; mkdir -p $GVD
echo 'nftset=/googlevideo.com/4#inet#zapret2_luci_gvn#gvdns4' > $GVD/zapret2-luci-gvn.conf
echo 'bogus-nxdomain=74.125.104.0/24' > $GVD/zapret2-luci-gvf.conf
echo '0.0.0.0 rr1---sn-dead.googlevideo.com' > /tmp/gvn.hosts
nft add table inet zapret2_luci_gvn; nft add chain inet zapret2_luci_gvn luci_gvban '{ type filter hook forward priority filter - 1; }'
echo '3 30 ip' > /etc/zapret2-luci/gvn.conf; : > /etc/zapret2-luci/gvfilt.on; : > /tmp/zapret2-fastfail.syn; : > /etc/zapret2-luci/fastfail.wsoff
[ -f /etc/zapret2-luci/pin.list ] && cp /etc/zapret2-luci/pin.list /tmp/gvk.pin
printf '%s\n' 'youtubei.googleapis.com|yt|1|172.217.118.4|1|172.217.114.4|x' 'i.ytimg.com|user|1|-||142.250.1.1|x' 'x.test|user|1|-||1.2.3.4|x' > /etc/zapret2-luci/pin.list
gvc() { DIAG_GVN_CONFDIR=$GVD DIAG_GVN_CALLS=/tmp/gvn.calls DIAG_GVN_HOSTS=/tmp/gvn.hosts $DG gvn clean; }
gvc > /tmp/gvn.log 2>&1; rc=$?
check "the leftovers of the video servers by name and their bans go on upgrade - table, both dnsmasq drop-ins (one restart), the ban hosts file, the state files" "[ $rc = 0 ] && ! nft list chain inet zapret2_luci_gvn luci_gvban >/dev/null 2>&1 && [ ! -f $GVD/zapret2-luci-gvf.conf ] && [ ! -f /tmp/gvn.hosts ] && grep -q 'dnsmasq restart' /tmp/gvn.calls && [ ! -f /etc/zapret2-luci/gvn.conf ] && [ ! -f /etc/zapret2-luci/gvfilt.on ] && [ ! -f /tmp/zapret2-fastfail.syn ] && [ ! -f /etc/zapret2-luci/fastfail.wsoff ]"
check "the pinned YouTube names go, the other pinned names stay" "! grep -q 'youtubei.googleapis.com\|i.ytimg.com' /etc/zapret2-luci/pin.list && grep -q '^x.test|' /etc/zapret2-luci/pin.list"
: > /tmp/gvn.calls; gvc > /tmp/gvn.log 2>&1
check "nothing left = the clean-up does nothing (no dnsmasq restart)" "[ ! -s /tmp/gvn.calls ]"
$DG pin add youtubei.googleapis.com > /tmp/pin.log 2>&1; rc=$?
check "a YouTube name is not pinned any more, by hand neither" "[ $rc != 0 ] && grep -q 'not a name that can be pinned' /tmp/pin.log && ! grep -q youtubei /etc/zapret2-luci/pin.list"
if [ -f /tmp/gvk.pin ]; then mv -f /tmp/gvk.pin /etc/zapret2-luci/pin.list; else rm -f /etc/zapret2-luci/pin.list; fi
FFCT=/opt/zapret2/init.d/openwrt/custom.d/50-luci-fastfail
echo '74.125.104.0/24' > /etc/zapret2-luci/fastfail.nets
ffc_out > /tmp/ffc.log
check "the watcher has no SYN limit and no mark of the video servers by name any more; its rules follow the filtered networks" "grep -q 'ff_watch:t=1500' /tmp/ffc.log && ! grep -q 'syn=' /tmp/ffc.log && ! grep -q '0x00300000' /tmp/ffc.log"
mkdir -p $(dirname $FFCT); cp /usr/share/zapret2-luci/fastfail.custom $FFCT
$DG fastfail mode others on >/dev/null 2>&1; $DG fastfail devapply >/dev/null 2>&1
nft list table inet zapret2_luci_ffdev > /tmp/gvf.nft 2>&1
check "the watcher marks the devices' connections to the filtered networks only" "grep -q 'ip daddr 74.125.104.0/24 tcp dport 443 counter' /tmp/gvf.nft && ! grep -q '0x00300000' /tmp/gvf.nft"
rm -f $FFCT; $DG fastfail mode others off >/dev/null 2>&1; nft delete table inet zapret2_luci_ffdev 2>/dev/null; rm -f /etc/zapret2-luci/fastfail.nets
for f in skipcache.modes skipcache.nets; do [ -f /etc/zapret2-luci/$f ] && cp /etc/zapret2-luci/$f /tmp/gvk.$f; done
echo '85.113.32.0/24' > /etc/zapret2-luci/skipcache.nets; printf '%s\n' '*|on|on|1||' > /etc/zapret2-luci/skipcache.modes
$DG skipcache apply >/dev/null 2>&1
nft list table inet zapret2_luci_skipcache > /tmp/gvc.nft 2>&1
check "the cache switch refuses the caches the check found, no mark of caches by name" "grep -qF 'ip daddr @cache tcp dport 443 counter packets 0 bytes 0 reject with tcp reset comment \"*|rt\"' /tmp/gvc.nft && ! grep -q '0x00100000' /tmp/gvc.nft"
nft delete table inet zapret2_luci_skipcache 2>/dev/null
for f in skipcache.modes skipcache.nets; do if [ -f /tmp/gvk.$f ]; then mv -f /tmp/gvk.$f /etc/zapret2-luci/$f; else rm -f /etc/zapret2-luci/$f; fi; done
rm -rf $GVD /tmp/gvn.* /tmp/gvf.nft /tmp/gvc.nft /tmp/ffc.log
GVD=/tmp/gvnd; rm -rf $GVD /tmp/gvn.calls /tmp/zapret2.d/gvn.*; mkdir -p $GVD; nft delete table inet zapret2_luci_gvn 2>/dev/null
gvx() { DIAG_GVN_CONFDIR=$GVD DIAG_GVN_CALLS=/tmp/gvn.calls DIAG_GVN_DNSMASQ="${GVDM:-Compile time options: IPv6 nftset}" DIAG_C6_WAN6=${C6W:-0} $DG "$@"; }
for f in skipcache.modes skipcache.nets; do [ -f /etc/zapret2-luci/$f ] && cp /etc/zapret2-luci/$f /tmp/gvk.$f; done
echo '85.113.32.0/24' > /etc/zapret2-luci/skipcache.nets; printf '%s\n' '*|on|on|1||' > /etc/zapret2-luci/skipcache.modes
gvx skipcache apply > /tmp/gvn.log 2>&1
check "removal drops the active Google video table and dnsmasq rules even when the cache switch is on" "nft list table inet zapret2_luci_gvn >/dev/null 2>&1 && [ -f $GVD/zapret2-luci-gvn.conf ] && gvx gvn remove && ! nft list table inet zapret2_luci_gvn >/dev/null 2>&1 && [ ! -f $GVD/zapret2-luci-gvn.conf ]"
: > /tmp/gvn.calls
gvx skipcache apply > /tmp/gvn.log 2>&1
nft list table inet zapret2_luci_gvn > /tmp/gvn.nft 2>&1; nft list table inet zapret2_luci_skipcache > /tmp/gvc.nft 2>&1
grep -E 'ct mark set' /tmp/gvn.nft | sed 's/^[[:space:]]*/    /'; sed 's/^/    drop-in: /' $GVD/zapret2-luci-gvn.conf 2>/dev/null
check "cache by name: with the cache switch in use dnsmasq lists every *.googlevideo.com (one restart) and the router marks Google's servers and the caches apart" "grep -qx 'nftset=/googlevideo.com/4#inet#zapret2_luci_gvn#gvdns4' $GVD/zapret2-luci-gvn.conf && [ \"\$(grep -c 'dnsmasq restart' /tmp/gvn.calls)\" = 1 ] && grep -q 'ip daddr @gvdns4 ip daddr @goog4 ct mark set ct mark | 0x00200000' /tmp/gvn.nft && grep -q 'ip daddr @gvdns4 ip daddr != @goog4 ct mark set ct mark | 0x00100000' /tmp/gvn.nft && ! grep -q 'luci_gvban\|luci_gvout\|gvdead4' /tmp/gvn.nft"
check "cache by name: the cache switch refuses and counts every cache by its mark too, and counts Google's servers by theirs" "grep -qF 'ct mark & 0x00100000 != 0x00000000 tcp dport 443 counter packets 0 bytes 0 reject with tcp reset comment \"*|rt\"' /tmp/gvc.nft && gvx skipcache status | grep -qx 'byname|on|0'"
grep -E 'scopen|@gact' /tmp/gvc.nft | sed 's/^[[:space:]]*/    /' | cut -c1-170
check "stuck player: where the cache is refused the table notes Google's video data per device and opens the cache to a device that still knocks 15 s after its first refusal with no such data (first refusal noted, later one accepted and counted, kept open while it uses the cache)" "grep -q 'set scopen' /tmp/gvc.nft && grep -q 'ct direction reply meta length > 1000 ct mark & 0x00200000 != 0x00000000 update @gact { ip daddr }' /tmp/gvc.nft && grep -qE '(tcp flags & \\(syn \\| ack\\) == syn|tcp flags syn / syn,ack) ip saddr != @scb add @sca \\{ ip saddr \\} add @scb \\{ ip saddr \\}' /tmp/gvc.nft && grep -qE 'ip saddr @scb ip saddr != @sca ip saddr != @gact add @scopen \\{ ip saddr \\} counter packets 0 bytes 0 accept comment \"\\*\\|op\"' /tmp/gvc.nft && grep -q 'ip saddr @scopen ip daddr @cache update @scopen { ip saddr }' /tmp/gvc.nft && grep -q 'ip saddr @scopen ip daddr @cache counter packets 0 bytes 0 accept' /tmp/gvc.nft && gvx skipcache status | grep -qx 'open|on|0|0|0'"
check "stuck player: the opening rule stands before the refusal" "awk '/add @scopen/ { a = NR } /reject with tcp reset comment \"\\*\\|rt\"/ && !b { b = NR } END { exit !(a && b && a < b) }' /tmp/gvc.nft"
check "manual cache refusal ignores rate hints" "! grep -q '@scslow' /tmp/gvc.nft"
printf '%s\n' '*|auto|on|1||' 'aa:bb:cc:dd:ee:01|on|on|1||' 'aa:bb:cc:dd:ee:02|auto|on|1||' > /etc/zapret2-luci/skipcache.modes
gvx skipcache apply >/dev/null 2>&1
nft list chain inet zapret2_luci_skipcache luci_screfuse > /tmp/slow.nft
check "automatic cache retry is scoped to new client connections after explicit device policy" "awk '/ct state established return/ {a=NR} /ee:01.*reject/ {b=NR} /ee:01.*@scslow/ {bad=1} /ee:02.*@scslow/ && !c {c=NR} /ee:02.*reject/ && !d {d=NR} END {exit !(!bad && a && a<b && b<c && c<d)}' /tmp/slow.nft"
(
	sed -n '/^sc_rates()$/,/^}/p; /^sc_rate_tick()$/,/^)/p; /^sc_trial_allowed()$/,/^}/p; /^pd_re() /p; /^pd_mode() /p; /^pd_line() /p; /^pd_others() /p; /^pd_state()$/,/^}/p' "$DG" > /tmp/slow.sh
	. /tmp/slow.sh
	WORK=$(mktemp -d) || exit 1; YT_RAM=$WORK/yt
	SC_MODES=/etc/zapret2-luci/skipcache.modes
	C6_STAT=$WORK/c6; stamp=1200
	pd_now() { echo "$stamp"; }
	c6_active() { return 0; }
	zap_log() { :; }
	FF_CD=/tmp/slow.sh SC_T=zapret2_luci_skipcache SC_HIDDEN=/tmp/slow.hidden SC_NOOPEN=/tmp/slow.disabled
	ff_rate_mode() { echo on; }
	printf '%s\n' '1190 192.168.77.6 74.125.104.231 375000' '900 192.168.77.5 74.125.104.231 375000' '1190 999.1.1.1 74.125.104.231 375000' > /tmp/zapret2-fastfail.rate
	[ "$(sc_rates | wc -l)" = 1 ] || exit 1
	echo "192.168.77.6 1199 600000" > "$C6_STAT.clients"
	sc_rate_tick
	[ ! -s "$YT_RAM.retry" ] || exit 1
	echo "192.168.77.7 1199 600000" > "$C6_STAT.clients"
	sc_rate_tick
	nft list set inet "$SC_T" scslow | grep -q '192.168.77.6' || exit 1
	echo "1290 192.168.77.6 32001 198.51.100.1 tcp 385000 cache 1 0 1258 4" > "$YT_RAM.flows"
	stamp=1321
	sc_rate_tick
	grep -q 'ineffective 3121' "$YT_RAM.retry" || exit 1
	echo '1322 192.168.77.6 74.125.104.231 375000' > /tmp/zapret2-fastfail.rate
	stamp=1323
	sc_rate_tick
	[ "$(wc -l < "$YT_RAM.trials")" = 2 ] || exit 1
	rm -f "$WORK"/*; rmdir "$WORK"
) && ok "slow video: timed entry only for the affected device" || bad "slow video timed cache retry"
rm -f /tmp/zapret2-fastfail.rate /tmp/slow.nft /tmp/slow.sh
printf '%s\n' '*|on|on|1||' > /etc/zapret2-luci/skipcache.modes
gvx skipcache apply >/dev/null 2>&1
nft add element inet zapret2_luci_skipcache scopen '{ 192.168.77.7 }'; gvx skipcache apply > /dev/null 2>&1
nft add element inet zapret2_luci_skipcache sca '{ 192.0.2.3 }'
gvx skipcache apply >/dev/null 2>&1
check "same cache rules keep learned clients and report capacity" "nft list set inet zapret2_luci_skipcache sca | grep -q 192.0.2.3 && gvx monitor | grep -qx 'set|sca|1|512'"
SO1=$(nft list set inet zapret2_luci_skipcache scopen 2>/dev/null | tr -s ' 	
' ' ')
nft delete table inet zapret2_luci_skipcache 2>/dev/null; echo 192.168.77.8 > /etc/zapret2-luci/skipcache.opened; gvx skipcache apply > /dev/null 2>&1
SO2=$(nft list set inet zapret2_luci_skipcache scopen 2>/dev/null | tr -s ' 	
' ' ')
check "stuck player: a device that was given the cache keeps it - over a rebuild of the table, after a reboot (the saved list), a week without the cache ends it (was 10 minutes)" "echo '$SO1' | grep -q '192.168.77.7' && echo '$SO1' | grep -q 'timeout 7d' && echo '$SO2' | grep -q '192.168.77.8' && ! echo '$SO2' | grep -q '192.168.77.7'"
nft delete table inet zapret2_luci_skipcache 2>/dev/null; rm -f /etc/zapret2-luci/skipcache.opened; gvx skipcache apply > /dev/null 2>&1
gvx skipcache open off > /tmp/gvn.open 2>&1; nft list table inet zapret2_luci_skipcache > /tmp/gvc.nft2 2>&1
check "stuck player: 'skipcache open off' takes it out (the cache is only refused), 'open on' puts it back; the minute step keeps the choice" "grep -qx 'open|off' /tmp/gvn.open && ! grep -q scopen /tmp/gvc.nft2 && grep -q 'reject with tcp reset' /tmp/gvc.nft2 && gvx tick >/dev/null 2>&1 && ! nft list set inet zapret2_luci_skipcache scopen >/dev/null 2>&1 && gvx skipcache open on | grep -qx 'open|on|0|0|0' && nft list set inet zapret2_luci_skipcache scopen >/dev/null 2>&1"
gvx skipcache apply >/dev/null 2>&1; gvx tick >/dev/null 2>&1
check "cache by name: again and by the minute step = nothing more (no second restart of dnsmasq)" "[ \"\$(grep -c 'dnsmasq restart' /tmp/gvn.calls)\" = 1 ] && nft list chain inet zapret2_luci_gvn luci_gvmark >/dev/null 2>&1"
nft add chain inet zapret2_luci_gvn luci_gvban '{ type filter hook forward priority filter - 1; }'; sed -i 's/^[0-9][0-9]* /3 /' /tmp/zapret2.d/gvn.stamp
nft add element inet zapret2_luci_gvn gvdns6 '{ 2001:db8::33 timeout 10m }'
nft add element inet zapret2_luci_gvn gvdns4 '{ 74.125.104.230 }'
gvx tick >/dev/null 2>&1
check "cache by name: the table of an older build (with its ban chain) is rebuilt once, the addresses dnsmasq gave are kept" "! nft list chain inet zapret2_luci_gvn luci_gvban >/dev/null 2>&1 && grep -q '^4 ' /tmp/zapret2.d/gvn.stamp && nft list set inet zapret2_luci_gvn gvdns6 | grep -q '2001:db8::33 .*expires [0-9]m' && nft list set inet zapret2_luci_gvn gvdns4 | grep -q 74.125.104.230 && gvx skipcache status | grep -qx 'byname|on|1'"
check "cache names: automatic by default and not hidden while no video has come from Google's servers (a player may have no other server) - no 'no such name' line, the status says so" "! grep -q bogus $GVD/zapret2-luci-gvn.conf && gvx skipcache status | grep -qx 'hide|noalt|auto' && [ ! -f /tmp/zapret2.d/sc.hidden ]"
gvx skipcache hide on >/dev/null 2>&1
sed 's/^/    drop-in now: /' $GVD/zapret2-luci-gvn.conf 2>/dev/null
check "cache names: while every device is without the cache dnsmasq is told to answer 'no such name' for an address of the cache (the same drop-in), once switched on" "grep -qx 'bogus-nxdomain=85.113.32.0/24' $GVD/zapret2-luci-gvn.conf && gvx skipcache status | grep -qx 'hide|on|on' && [ -f /tmp/zapret2.d/sc.hidden ]"
check "cache names: the dnsmasq of this OpenWrt accepts that line" "dnsmasq --test --conf-file=/dev/null --bogus-nxdomain=85.113.32.0/24 2>&1 | grep -qi 'syntax check OK'"
hn0=$(grep -c 'dnsmasq restart' /tmp/gvn.calls)
echo 'aa:bb:cc:dd:ee:01|off|off|1||' >> /etc/zapret2-luci/skipcache.modes; gvx tick >/dev/null 2>&1
check "cache names: a device that has the cache = the names are resolved again for everybody (dnsmasq cannot answer per device), said so; one restart" "! grep -q bogus $GVD/zapret2-luci-gvn.conf && grep -q '^nftset=' $GVD/zapret2-luci-gvn.conf && gvx skipcache status | grep -qx 'hide|mixed|on' && [ ! -f /tmp/zapret2.d/sc.hidden ] && [ \"\$(grep -c 'dnsmasq restart' /tmp/gvn.calls)\" = $(( hn0 + 1 )) ]"
sed -i '/^aa:bb:cc:dd:ee:01|/d' /etc/zapret2-luci/skipcache.modes; gvx tick >/dev/null 2>&1
check "cache names: that device back without the cache = hidden again" "grep -qx 'bogus-nxdomain=85.113.32.0/24' $GVD/zapret2-luci-gvn.conf && gvx skipcache status | grep -qx 'hide|on|on'"
gvx skipcache hide off > /tmp/gvn.hide 2>&1; gvx tick >/dev/null 2>&1
check "cache names: 'skipcache hide off' takes the lines out and they stay out over the minute step; 'hide on' puts them back" "grep -qx 'hide|off|off' /tmp/gvn.hide && ! grep -q bogus $GVD/zapret2-luci-gvn.conf && gvx skipcache hide on | grep -qx 'hide|on|on' && grep -q bogus $GVD/zapret2-luci-gvn.conf"
echo "g|$(date +%s)|6|30" > /etc/zapret2-luci/skipcache.gain
rm -f /etc/zapret2-luci/skipcache.alt; gvx skipcache hide auto > /tmp/gvn.hauto 2>&1; gvx tick >/dev/null 2>&1; HA1=$(grep -c bogus $GVD/zapret2-luci-gvn.conf)
date +%s > /etc/zapret2-luci/skipcache.alt; gvx tick >/dev/null 2>&1; HA2=$(grep -c bogus $GVD/zapret2-luci-gvn.conf); HA3=$(gvx skipcache status | grep '^hide|')
nft add element inet zapret2_luci_skipcache scopen '{ 192.168.77.9 }' 2>/dev/null; gvx tick >/dev/null 2>&1; HA4=$(grep -c bogus $GVD/zapret2-luci-gvn.conf)
nft delete element inet zapret2_luci_skipcache scopen '{ 192.168.77.9 }' 2>/dev/null
SK=$(awk -F'|' '$1 == "*" { print $2 "," $3 "," $4; exit }' /etc/zapret2-luci/skipcache.modes)
cp /etc/zapret2-luci/skipcache.base /tmp/scbase.saved 2>/dev/null; echo "aa:bb:cc:dd:ee:02|$SK|6|0|0|0|0|6|0" >> /etc/zapret2-luci/skipcache.base
gvx tick >/dev/null 2>&1; HP1=$(grep -c bogus $GVD/zapret2-luci-gvn.conf); HP2=$(gvx skipcache status | grep '^hide|')
sed -i '/^aa:bb:cc:dd:ee:02|/d' /etc/zapret2-luci/skipcache.base; echo "aa:bb:cc:dd:ee:02|$SK|6|0|0|3|2|6|0" >> /etc/zapret2-luci/skipcache.base
gvx tick >/dev/null 2>&1; HP3=$(grep -c bogus $GVD/zapret2-luci-gvn.conf)
if [ -f /tmp/scbase.saved ]; then cp /tmp/scbase.saved /etc/zapret2-luci/skipcache.base; else rm -f /etc/zapret2-luci/skipcache.base; fi
echo $(( $(date +%s) - 700000 )) > /etc/zapret2-luci/skipcache.alt; gvx tick >/dev/null 2>&1; HP4=$(gvx skipcache status | grep '^hide|')
date +%s > /etc/zapret2-luci/skipcache.alt; gvx tick >/dev/null 2>&1
echo "    names, automatic: a knocking device $HP1 $HP2, gone to Google $HP3, old video $HP4 (key $SK)"
rm -f /etc/zapret2-luci/skipcache.gain; gvx tick >/dev/null 2>&1; HG1=$(cut -d'|' -f1 /etc/zapret2-luci/skipcache.gain 2>/dev/null); HG2=$(gvx skipcache status | grep '^hide|'); HG3=$(grep -c bogus $GVD/zapret2-luci-gvn.conf)
cp /etc/zapret2-luci/skipcache.base /tmp/scbase.saved 2>/dev/null; HGR=$(gvx skipcache status | sed -n 's/^gain|m|[0-9]*|\([0-9]*|[0-9]*\)|.*/\1/p')
echo "m|$(( $(date +%s) - 4000 ))|$HGR" > /etc/zapret2-luci/skipcache.gain; echo "aa:bb:cc:dd:ee:03|$SK|1|0|0|40|40|1|0" >> /etc/zapret2-luci/skipcache.base
gvx tick >/dev/null 2>&1; HG4=$(cut -d'|' -f1,3,4 /etc/zapret2-luci/skipcache.gain); HG5=$(gvx skipcache status | grep '^hide|')
sed -i '/^aa:bb:cc:dd:ee:03|/d' /etc/zapret2-luci/skipcache.base; echo "m|$(( $(date +%s) - 4000 ))|$HGR" > /etc/zapret2-luci/skipcache.gain; echo "aa:bb:cc:dd:ee:03|$SK|8|0|0|40|40|8|0" >> /etc/zapret2-luci/skipcache.base
gvx tick >/dev/null 2>&1; HG6=$(cut -d'|' -f1,3,4 /etc/zapret2-luci/skipcache.gain); HG7=$(grep -c bogus $GVD/zapret2-luci-gvn.conf)
echo "g|$(( $(date +%s) - 700000 ))|8|40" > /etc/zapret2-luci/skipcache.gain; gvx tick >/dev/null 2>&1; HG8=$(cut -d'|' -f1 /etc/zapret2-luci/skipcache.gain); HG9=$(grep -c bogus $GVD/zapret2-luci-gvn.conf)
if [ -f /tmp/scbase.saved ]; then cp /tmp/scbase.saved /etc/zapret2-luci/skipcache.base; else rm -f /etc/zapret2-luci/skipcache.base; fi
echo "g|$(date +%s)|6|30" > /etc/zapret2-luci/skipcache.gain; gvx tick >/dev/null 2>&1
echo "    names, measured: start $HG1 $HG2 $HG3 (baseline $HGR), few refusals $HG4 $HG5, many $HG6 $HG7, a week later $HG8 $HG9"
check "cache names, automatic, measured: with the names resolved the refusals of the cache are counted over 30 video connections and an hour - few = not hidden (the status says so), 6 or more = hidden; a week later it measures again with the names resolved" "[ '$HG1' = m ] && [ '$HG2' = 'hide|measure|auto' ] && [ '$HG3' = 0 ] && [ '$HG4' = 'n|1|40' ] && [ '$HG5' = 'hide|nogain|auto' ] && [ '$HG6' = 'g|8|40' ] && [ '$HG7' -ge 1 ] && [ '$HG8' = m ] && [ '$HG9' = 0 ]"
check "cache names, automatic: not hidden while a device knocks at the refused cache and has not gone to Google's servers (the status says so), hidden again once it has gone there; Google's video older than 7 days does not count" "[ '$HP1' = 0 ] && [ '$HP2' = 'hide|pending|auto' ] && [ '$HP3' -ge 1 ] && [ '$HP4' = 'hide|noalt|auto' ]"
check "cache names, automatic: not hidden until devices are seen to get video from Google's servers, hidden once they are, and not while a device was given the cache as a stuck player" "grep -qx 'hide|noalt|auto' /tmp/gvn.hauto && [ '$HA1' = 0 ] && [ '$HA2' -ge 1 ] && [ '$HA3' = 'hide|on|auto' ] && [ '$HA4' = 0 ]"
rm -f /etc/zapret2-luci/skipcache.alt; gvx skipcache hide on > /dev/null 2>&1; gvx tick >/dev/null 2>&1
mkdir -p /tmp/gvn.dns/cloudflare; echo 85.113.32.141 > /tmp/gvn.dns/cloudflare/rr2---sn-zzzzzzzzz-304e.googlevideo.com; echo 1.2.3.4 > /tmp/gvn.dns/cloudflare/nosuch-zz.googlevideo.com
check "cache names: the router's own checks still find the address of a hidden cache server (asked over DoH), and only of a cache server" "[ \"\$(DIAG_TEST=1 DIAG_DNS_TEST=/tmp/gvn.dns $DG _ytips rr2---sn-zzzzzzzzz-304e.googlevideo.com)\" = 85.113.32.141 ] && [ -z \"\$(DIAG_TEST=1 DIAG_DNS_TEST=/tmp/gvn.dns $DG _ytips nosuch-zz.googlevideo.com)\" ]"
GVDM='Compile time options: IPv6 no-nftset' gvx tick >/dev/null 2>&1
check "cache names: a dnsmasq without nftset still hides the names (the drop-in has only those lines)" "grep -qx 'bogus-nxdomain=85.113.32.0/24' $GVD/zapret2-luci-gvn.conf && ! grep -q nftset= $GVD/zapret2-luci-gvn.conf && GVDM='Compile time options: no-nftset' gvx skipcache status | grep -qx 'hide|on|on'"
gvx tick >/dev/null 2>&1
GVDM='Compile time options: IPv6 no-nftset no-bogus' gvx tick > /tmp/gvn.log 2>&1
nft list table inet zapret2_luci_skipcache > /tmp/gvc.nft 2>&1
check "cache by name: a dnsmasq without nftset - nothing listed, said so; the cache switch works from the networks the YouTube check found" "[ ! -f $GVD/zapret2-luci-gvn.conf ] && ! nft list table inet zapret2_luci_gvn >/dev/null 2>&1 && ! grep -q '0x00100000' /tmp/gvc.nft && grep -q 'ip daddr @cache tcp dport 443 counter' /tmp/gvc.nft && GVDM='Compile time options: no-nftset no-bogus' gvx skipcache status | grep -qx 'byname|nonftset'"
gvx tick >/dev/null 2>&1; n1=$(grep -c 'dnsmasq restart' /tmp/gvn.calls)
printf '%s\n' '*|off|off|1||' > /etc/zapret2-luci/skipcache.modes; gvx tick >/dev/null 2>&1
check "cache by name: the cache switch off for everybody = the list is gone with it (one more restart of dnsmasq)" "[ ! -f $GVD/zapret2-luci-gvn.conf ] && ! nft list table inet zapret2_luci_gvn >/dev/null 2>&1 && [ \"\$(grep -c 'dnsmasq restart' /tmp/gvn.calls)\" = $(( n1 + 1 )) ]"
rm -f /etc/zapret2-luci/cache6.* /tmp/zapret2.d/c6.* /tmp/c6.calls
printf '%s\n' '*|on|on|1||' > /etc/zapret2-luci/skipcache.modes
[ -f /tmp/zapret2.d/yt-isp ] && cp /tmp/zapret2.d/yt-isp /tmp/c6.ispk
printf '%s\n' 'rr1---sn-zzzzzzzzz-304e.googlevideo.com 85.113.32.140' 'rr2---sn-zzzzzzzzz-304e.googlevideo.com 85.113.32.141' 'rr3---sn-zzzzzzzzz-304e.googlevideo.com 85.113.32.142' > /tmp/zapret2.d/yt-isp
mkdir -p /tmp/gvn.dns/aaaa; echo 2a02:2698:6800:1::c > /tmp/gvn.dns/aaaa/rr1---sn-zzzzzzzzz-304e.googlevideo.com; echo 2a02:2698:6800:1::d > /tmp/gvn.dns/aaaa/rr2---sn-zzzzzzzzz-304e.googlevideo.com; echo 2a02:2698:6800:1::e > /tmp/gvn.dns/aaaa/rr3---sn-zzzzzzzzz-304e.googlevideo.com
c6x() { C6W=${C6W6:-1} DIAG_C6_SOCK=${C6S:-1} DIAG_C6_REACH='2a02:2698:6800:1::c 2a02:2698:6800:1::d' DIAG_C6_CALLS=/tmp/c6.calls DIAG_DNS_TEST=/tmp/gvn.dns gvx "$@"; }
c6x skipcache apply > /tmp/c6.log 2>&1
nft list table inet zapret2_luci_skipcache > /tmp/c6.nft 2>&1
grep -E 'cache6|2a02' /tmp/c6.nft | sed 's/^[[:space:]]*/    v6: /' | cut -c1-150
sed 's/^/    map: /' /etc/zapret2-luci/cache6.map 2>/dev/null; grep -E 'redirect|c6' /tmp/c6.nft | sed 's/^[[:space:]]*/    /' | cut -c1-150
check "cache over IPv6: with IPv6 on WAN each cache server that answers over IPv6 gets a relay port (one that does not answer is left out)" "[ \"\$(cat /etc/zapret2-luci/cache6.map)\" = '85.113.32.140 2a02:2698:6800:1::c
85.113.32.141 2a02:2698:6800:1::d' ] && grep -qx 'start 18501=2a02:2698:6800:1::c 18601@6=85.113.32.140 18502=2a02:2698:6800:1::d 18602@6=85.113.32.141 L18499=/tmp/zapret2.d/c6.learn' /tmp/c6.calls"
check "cache over IPv6: a device's TCP 443 to those servers is redirected to their relay ports (a counter per rule), the other cache addresses are refused as before" "grep -qE 'tcp dport 443 ip daddr @c6k counter packets 0 bytes 0 redirect to :ip daddr map @c6 comment \"\\*\\|r6\"' /tmp/c6.nft && grep -q '85.113.32.140 : 18501' /tmp/c6.nft && grep -q '85.113.32.141 : 18502' /tmp/c6.nft && grep -q 'ip daddr @cache tcp dport 443 counter packets 0 bytes 0 reject with tcp reset' /tmp/c6.nft"
check "dual stack: a device that reaches the cache over IPv6 is redirected to the relay port that goes on over IPv4, QUIC and other cache addresses over IPv6 are refused" "grep -qF 'ip6 daddr @c6k6 counter packets 0 bytes 0 redirect to :ip6 daddr map @c66 comment' /tmp/c6.nft && grep -qF '2a02:2698:6800:1::c : 18601' /tmp/c6.nft && grep -qF '2a02:2698:6800:1::/64' /tmp/c6.nft && grep -qF 'ip6 daddr @cache6 udp dport 443 counter packets 0 bytes 0 reject' /tmp/c6.nft && grep -qF 'ip6 daddr @cache6 tcp dport 443 counter packets 0 bytes 0 reject with tcp reset' /tmp/c6.nft"
check "cache over IPv6: the status says so, and the names of the cache are resolved while it works (no 'no such name' lines)" "c6x skipcache status | grep -qE '^via6\\|on\\|2\\|' && ! grep -q bogus $GVD/zapret2-luci-gvn.conf 2>/dev/null && ! c6x skipcache status | grep -qx 'hide|on|on'"
n1=$(grep -c . /tmp/c6.calls); c6x tick >/dev/null 2>&1; c6x skipcache apply >/dev/null 2>&1
check "cache over IPv6: the minute step and another apply start nothing again" "[ \"\$(grep -c . /tmp/c6.calls)\" = $n1 ]"
echo 'aa:bb:cc:dd:ee:02|off|off|1||' >> /etc/zapret2-luci/skipcache.modes; c6x skipcache apply >/dev/null 2>&1; nft list chain inet zapret2_luci_skipcache luci_scnat > /tmp/c6.nft 2>&1
check "cache over IPv6: a device that has the cache is let past the relay" "grep -q 'ether saddr aa:bb:cc:dd:ee:02 return' /tmp/c6.nft"
sed -i '/^aa:bb:cc:dd:ee:02|/d' /etc/zapret2-luci/skipcache.modes
nft list table inet zapret2_luci_skipcache > /tmp/c6.nft 2>&1
check "cache over IPv6: a cache address without a relay port and not known to lack IPv6 goes to the relay's learn port (4 a minute at most), a known one without IPv6 is refused as before" "grep -qF 'ip daddr @cache ip daddr != @c6no limit rate 4/minute burst 4 packets counter packets 0 bytes 0 redirect to :18499' /tmp/c6.nft && nft list set inet zapret2_luci_skipcache c6no | grep -q '85.113.32.142'"
cp /etc/hosts /tmp/c6.hosts
printf '%s\n' '85.113.32.150 rr1---sn-zzzzzzzzz-bvwe.googlevideo.com' '85.113.32.151 rr2---sn-zzzzzzzzz-bvwe.googlevideo.com' '9.9.9.9 rr3---sn-zzzzzzzzz-bvwe.googlevideo.com' >> /etc/hosts
echo 2a02:2698:a100:3::c > /tmp/gvn.dns/aaaa/rr1---sn-zzzzzzzzz-bvwe.googlevideo.com
printf '%s\n' 'rr2---sn-zzzzzzzzz-bvwe.googlevideo.com' 'rr1---sn-zzzzzzzzz-304e.googlevideo.com' 'evil.example.com' > /tmp/zapret2.d/c6.learn
c6y() { C6W=1 DIAG_C6_SOCK=1 DIAG_C6_REACH='2a02:2698:6800:1::c 2a02:2698:6800:1::d 2a02:2698:a100:3::c' DIAG_C6_CALLS=/tmp/c6.calls DIAG_DNS_TEST=/tmp/gvn.dns gvx "$@"; }
n2=$(grep -c . /tmp/c6.calls); c6y tick >/dev/null 2>&1
nft list table inet zapret2_luci_skipcache > /tmp/c6.nft 2>&1
sed 's/^/    names: /' /etc/zapret2-luci/cache6.names 2>/dev/null; sed 's/^/    map: /' /etc/zapret2-luci/cache6.map; echo "    no IPv6: $(tr '\n' ' ' < /tmp/zapret2.d/c6.no6)"; tail -n 1 /tmp/c6.calls | sed 's/^/    /'
check "cache over IPv6: a name the relay learned from a device's connection brings in the servers of its cluster (inside the cache networks only; a known name and a foreign one are ignored), kept in /etc" "[ \"\$(cat /etc/zapret2-luci/cache6.names)\" = 'rr1---sn-zzzzzzzzz-bvwe.googlevideo.com 85.113.32.150
rr2---sn-zzzzzzzzz-bvwe.googlevideo.com 85.113.32.151' ] && [ ! -f /tmp/zapret2.d/c6.learn ]"
check "cache over IPv6: the learned server that answers over IPv6 gets a relay port at once (relay restarted, rules rebuilt), the one without IPv6 joins the refused ones" "grep -qx '85.113.32.150 2a02:2698:a100:3::c' /etc/zapret2-luci/cache6.map && [ \"\$(grep -c . /tmp/c6.calls)\" = $(( n2 + 1 )) ] && tail -n 1 /tmp/c6.calls | grep -q ' 18503=2a02:2698:a100:3::c 18603@6=85.113.32.150 L18499=' && grep -q '85.113.32.150 : 18503' /tmp/c6.nft && nft list set inet zapret2_luci_skipcache c6no | grep -q '85.113.32.151' && nft list set inet zapret2_luci_skipcache c6no | grep -q '85.113.32.142'"
rm -f /tmp/zapret2.d/yt-isp.keep162; mv /tmp/zapret2.d/yt-isp /tmp/zapret2.d/yt-isp.keep162; rm -f /tmp/zapret2.d/c6.at; c6y tick >/dev/null 2>&1
check "cache over IPv6: the learned servers stay when the list of the YouTube check is gone (a reboot)" "grep -qx '85.113.32.150 2a02:2698:a100:3::c' /etc/zapret2-luci/cache6.map"
mv -f /tmp/zapret2.d/yt-isp.keep162 /tmp/zapret2.d/yt-isp; cp -f /tmp/c6.hosts /etc/hosts; rm -f /etc/zapret2-luci/cache6.names /etc/zapret2-luci/cache6.map /tmp/zapret2.d/c6.at /tmp/gvn.dns/aaaa/rr1---sn-zzzzzzzzz-bvwe.googlevideo.com; c6x tick >/dev/null 2>&1; n1=$(grep -c . /tmp/c6.calls)
kill $(cat /tmp/zapret2.d/c6.pid 2>/dev/null) 2>/dev/null; sleep 1; c6x tick >/dev/null 2>&1
check "cache over IPv6: a relay that died is started again by the minute step" "[ \"\$(grep -c . /tmp/c6.calls)\" = $(( n1 + 1 )) ]"
c6x skipcache via6 off > /tmp/c6.st 2>&1; c6x tick >/dev/null 2>&1
check "cache over IPv6: 'skipcache via6 off' stops the relay, takes its rules out and the names are hidden again; 'via6 on' brings it back" "grep -qx 'via6|off' /tmp/c6.st && ! nft list chain inet zapret2_luci_skipcache luci_scnat >/dev/null 2>&1 && [ ! -s /tmp/zapret2.d/c6.pid ] && grep -q bogus $GVD/zapret2-luci-gvn.conf && c6x skipcache via6 on | grep -qE '^via6\\|on\\|2' && nft list chain inet zapret2_luci_skipcache luci_scnat >/dev/null 2>&1"
C6W6=0 c6x tick >/dev/null 2>&1
check "cache over IPv6: no IPv6 on WAN = not used, said so, the cache is refused and hidden as before" "C6W6=0 c6x skipcache status | grep -qx 'via6|nowan6' && ! nft list chain inet zapret2_luci_skipcache luci_scnat >/dev/null 2>&1 && grep -q 'ip daddr @cache tcp dport 443 counter' /tmp/c6.nft2 2>/dev/null || { nft list table inet zapret2_luci_skipcache > /tmp/c6.nft2 2>&1; C6W6=0 c6x skipcache status | grep -qx 'via6|nowan6' && ! grep -q luci_scnat /tmp/c6.nft2 && grep -q 'reject with tcp reset' /tmp/c6.nft2; }"
C6S=0 c6x tick >/dev/null 2>&1
check "cache over IPv6: no ucode socket module (OpenWrt 23.05) = not used, said so" "C6S=0 c6x skipcache status | grep -qx 'via6|nosock'"
kill $(cat /tmp/zapret2.d/c6.pid 2>/dev/null) 2>/dev/null; rm -f /tmp/zapret2.d/c6.* /tmp/c6.calls
if ucode -l socket -e 'exit(0)' >/dev/null 2>&1; then
	rm -f /tmp/c6t.stat
	ucode /usr/share/zapret2-luci/cache6.uc /tmp/c6t.stat 18501=127.0.0.1 18601@6=127.0.0.1 > /tmp/c6t.out 2>&1 &
	C6P=$!
	sleep 1
	c6code=$(curl -sk -m 8 -o /tmp/c6.page -w '%{http_code}' -H 'Host: open.test' --connect-to 85.113.32.140:443:127.0.0.1:18501 https://85.113.32.140/ 2>/dev/null)
	c6code6=$(curl -sk -m 8 -o /tmp/c6.page6 -w '%{http_code}' -H 'Host: open.test' --connect-to '85.113.32.140:443:[::1]:18601' https://85.113.32.140/ 2>/dev/null)
	echo "    through the relay: IPv4 side HTTP $c6code, $(wc -c < /tmp/c6.page 2>/dev/null) bytes; IPv6 side HTTP $c6code6"
	check "cache over IPv6: for real - a TLS connection through the relay port of a cache address reaches the other server and comes back untouched (the page arrives, the relay counted it)" "[ \"$c6code\" = 200 ] && [ -s /tmp/c6.page ] && sleep 6 && awk '{ exit !(\$2 >= 1 && \$3 >= 1 && \$6 > 0) }' /tmp/c6t.stat"
	check "relay statistics count bytes sent to the client" "awk '\$1==\"127.0.0.1\" && \$3>0 {ok=1} END{exit !ok}' /tmp/c6t.stat.clients"
	check "dual stack: the relay also listens on IPv6 and carries such a connection on over IPv4 (the same page arrives)" "[ \"$c6code6\" = 200 ] && cmp -s /tmp/c6.page /tmp/c6.page6"
	check "cache over IPv6: the relay is one process and survives eight connections at once" "for i in 1 2 3 4 5 6 7 8; do curl -sk -m 8 -o /dev/null -H 'Host: open.test' --connect-to 85.113.32.140:443:127.0.0.1:18501 https://85.113.32.140/ & done; wait \$(jobs -p | grep -vx $C6P) 2>/dev/null; kill -0 $C6P && [ \"\$(curl -sk -m 8 -o /dev/null -w '%{http_code}' -H 'Host: open.test' --connect-to 85.113.32.140:443:127.0.0.1:18501 https://85.113.32.140/)\" = 200 ]"
	kill $C6P 2>/dev/null; wait $C6P 2>/dev/null
	rm -f /tmp/c6t.learn; ucode /usr/share/zapret2-luci/cache6.uc /tmp/c6t.stat 18501=127.0.0.1 L18499=/tmp/c6t.learn > /tmp/c6t.out 2>&1 &
	C6P=$!; sleep 1
	for n in rr3---sn-zzzzzzzzz-bvwe.googlevideo.com rr3---sn-zzzzzzzzz-bvwe.googlevideo.com www.example.com; do curl -sk -m 5 -o /dev/null --connect-to $n:443:127.0.0.1:18499 https://$n/; done
	curl -s -m 3 -o /dev/null http://127.0.0.1:18499/; sleep 1
	echo "    learned: $(tr '\n' ' ' < /tmp/c6t.learn 2>/dev/null)"
	check "cache over IPv6: for real - the learn port reads the server name of a TLS connection, writes a video server name once, ignores other names and what is not TLS, and the relay keeps running" "[ \"\$(cat /tmp/c6t.learn)\" = 'rr3---sn-zzzzzzzzz-bvwe.googlevideo.com' ] && kill -0 $C6P && [ \"\$(curl -sk -m 8 -o /dev/null -w '%{http_code}' -H 'Host: open.test' --connect-to 85.113.32.140:443:127.0.0.1:18501 https://85.113.32.140/)\" = 200 ]"
	kill $C6P 2>/dev/null; wait $C6P 2>/dev/null
	check "cache over IPv6: stopped - the relay process is gone" "! kill -0 $C6P 2>/dev/null"
fi
rm -f /etc/zapret2-luci/cache6.* /tmp/zapret2.d/c6.* /tmp/c6.* /tmp/zapret2.d/sc.c6
if [ -f /tmp/c6.ispk ]; then mv -f /tmp/c6.ispk /tmp/zapret2.d/yt-isp; else rm -f /tmp/zapret2.d/yt-isp; fi
nft delete table inet zapret2_luci_skipcache 2>/dev/null; nft delete table inet zapret2_luci_gvn 2>/dev/null
for f in skipcache.modes skipcache.nets; do if [ -f /tmp/gvk.$f ]; then mv -f /tmp/gvk.$f /etc/zapret2-luci/$f; else rm -f /etc/zapret2-luci/$f; fi; done
rm -rf $GVD /tmp/gvn.* /tmp/gvc.nft /tmp/zapret2.d/gvn.* /tmp/zapret2.d/sc.hidden /etc/zapret2-luci/skipcache.hide
rm -f /tmp/zapret2.d/tick.*
$DG tick >/dev/null 2>&1
sed 's/^/    /' /tmp/zapret2.d/tick.st 2>/dev/null | cut -c1-120
check "minute step: a run is recorded - when, how long, what each part answered; nothing left behind" "grep -qE '^last\|[0-9]+\|[0-9]+\$' /tmp/zapret2.d/tick.st && grep -q '^cache|' /tmp/zapret2.d/tick.st && grep -q '^watcher|' /tmp/zapret2.d/tick.st && grep -q '^pins|' /tmp/zapret2.d/tick.st && grep -q '^ytcheck|' /tmp/zapret2.d/tick.st && [ ! -f /tmp/zapret2.d/tick.pid ] && [ ! -f /tmp/zapret2.d/tick.cur ]"
printf '#!/bin/sh\nsleep 600\n' > /tmp/diag.sh; chmod 755 /tmp/diag.sh
/tmp/diag.sh & TKP=$!
cp /tmp/zapret2.d/tick.st /tmp/tick.before
echo "$TKP $(date +%s)" > /tmp/zapret2.d/tick.pid
$DG tick >/dev/null 2>&1
check "minute step: while the one before still runs (under 5 minutes) the next does nothing" "kill -0 $TKP && cmp -s /tmp/zapret2.d/tick.st /tmp/tick.before"
sleep 1; echo "$TKP $(( $(date +%s) - 400 ))" > /tmp/zapret2.d/tick.pid; echo cache > /tmp/zapret2.d/tick.cur
$DG tick >/dev/null 2>&1; sleep 1; wait $TKP 2>/dev/null
check "minute step: one that hangs for 5 minutes is ended and the step runs again" "! kill -0 $TKP 2>/dev/null && ! cmp -s /tmp/zapret2.d/tick.st /tmp/tick.before && [ ! -f /tmp/zapret2.d/tick.pid ]"
kill $TKP 2>/dev/null; rm -f /tmp/diag.sh /tmp/tick.before
echo "99999 $(date +%s)" > /tmp/zapret2.d/tick.pid; cp /tmp/zapret2.d/tick.st /tmp/tick.before; sleep 1
$DG tick >/dev/null 2>&1
check "minute step: a note of a run that is gone does not hold the next one" "! cmp -s /tmp/zapret2.d/tick.st /tmp/tick.before"
$DG ytauto on >/dev/null 2>&1
sed -i '/zapret2-luci-skipcache/d' /etc/crontabs/root 2>/dev/null
echo "last|$(( $(date +%s) - 900 ))|1" > /tmp/zapret2.d/tick.st; rm -f /tmp/zapret2.d/tick.warned
$DG skipcache status > /tmp/tick.st 2>&1
ls /tmp/zapret2.d/tick.* | tr '\n' ' ' | sed 's/^/    files: /'; echo; grep '^tick' /tmp/tick.st | sed 's/^/    /'; grep 'zapret2-luci-skipcache' /etc/crontabs/root | sed 's/^/    cron: /' | cut -c1-120
check "minute step: not run for 15 minutes and its cron line gone = the status says how long, the line is put back" "grep -qE '^tick\|[0-9]+\|1\|9[0-9][0-9]\$' /tmp/tick.st && grep -q 'diag.sh tick .*zapret2-luci-skipcache' /etc/crontabs/root && [ -s /tmp/zapret2.d/tick.warned ]"
n1=$(grep -c 'zapret2-luci-skipcache' /etc/crontabs/root); $DG skipcache status >/dev/null 2>&1
check "minute step: the repair is done once an hour at most, the line is there once" "[ \"$n1\" = 1 ] && [ \"\$(grep -c 'zapret2-luci-skipcache' /etc/crontabs/root)\" = 1 ]"
sed -i '/zapret2-luci-skipcache/d' /etc/crontabs/root; rm -f /tmp/zapret2.d/tick.warned; echo "last|$(date +%s)|1" > /tmp/zapret2.d/tick.st
$DG fastfail devapply >/dev/null 2>&1
check "minute step: its cron line missing at a start of zapret2 = put back at once, although the step ran a moment ago" "grep -q 'diag.sh tick .*zapret2-luci-skipcache' /etc/crontabs/root"
rm -f /tmp/zapret2.d/tick.* /tmp/tick.st /tmp/tick.before
FFC=/opt/zapret2/init.d/openwrt/custom.d/50-luci-fastfail
rm -f /etc/zapret2-luci/fastfail.nets
mv /tmp/zapret2.d/yt-nodes /tmp/yt-nodes.keep
$DG fastfail on > /tmp/ff.log 2>&1; rc=$?
check "fastfail: not switched on before a YouTube check found filtered servers" "[ $rc != 0 ] && grep -q 'run the YouTube check first' /tmp/ff.log && [ ! -f $FFC ] && $DG fastfail status | grep -qx 'ff|off'"
mv /tmp/yt-nodes.keep /tmp/zapret2.d/yt-nodes
uci set zapret2.config.FLOWOFFLOAD=software; uci commit zapret2; $LUCI/safe-apply.sh apply 0 sync >/dev/null 2>&1
$DG fastfail on > /tmp/ff.log 2>&1; rc=$?
check "fastfail: refused with flow offloading (a working handshake's answer would go past the watcher), the reason shown" "[ $rc != 0 ] && grep -q 'FLOWOFFLOAD=software' /tmp/ff.log && [ ! -f $FFC ] && $DG fastfail status | grep -q '^why|.*FLOWOFFLOAD=software'"
FFDC=$(uci -q get zapret2.config.DISABLE_CUSTOM)
uci set zapret2.config.DISABLE_CUSTOM=0; uci set zapret2.config.FLOWOFFLOAD=none; uci commit zapret2; $LUCI/safe-apply.sh apply 0 sync >/dev/null 2>&1
$DG fastfail on > /tmp/ff.log 2>&1; rc=$?
sed 's/^/    /' /tmp/ff.log | tail -n 2; $DG fastfail status | sed 's/^/    /'
check "fastfail: switched on - the networks of the filtered servers, the custom.d script, the Lua copy nfqws2 can read, custom.d enabled" "[ $rc = 0 ] && [ \"\$(cat /etc/zapret2-luci/fastfail.nets)\" = '${STUB_SILENT%.*}.0/24' ] && cmp -s $FFC /usr/share/zapret2-luci/fastfail.custom && [ \"\$(ls -l /etc/zapret2-luci/lua/fastfail.lua | cut -c1-10)\" = '-rw-r--r--' ] && [ \"\$(uci -q get zapret2.config.DISABLE_CUSTOM)\" = 0 ] && $DG fastfail status | grep -qx 'ff|on' && $DG fastfail status | grep -qx 'nets|${STUB_SILENT%.*}.0/24'"
check "fastfail: its custom.d script is valid shell and names only its own files" "sh -n $FFC && grep -q 'alloc_qnum QNUM_LUCI_FF' $FFC"
$DG fastfail off > /tmp/ff.log 2>&1; rc=$?
check "fastfail: custom.d was on, so it stays on" "[ \"\$(uci -q get zapret2.config.DISABLE_CUSTOM)\" = 0 ] && [ ! -f /etc/zapret2-luci/fastfail.custom-was-off ]"
check "fastfail: switched off - script and Lua copy gone" "[ $rc = 0 ] && [ ! -f $FFC ] && [ ! -f /etc/zapret2-luci/lua/fastfail.lua ] && $DG fastfail status | grep -qx 'ff|off'"
uci set zapret2.config.DISABLE_CUSTOM=1; uci commit zapret2
echo '# a script of the user' > /opt/zapret2/init.d/openwrt/custom.d/50-user-test
$DG fastfail on > /tmp/ff.log 2>&1; rc=$?
check "fastfail: custom.d off with another script in it = refused, the script named, nothing switched" "[ $rc != 0 ] && grep -q 'would also start 50-user-test' /tmp/ff.log && [ ! -f $FFC ] && [ \"\$(uci -q get zapret2.config.DISABLE_CUSTOM)\" = 1 ] && $DG fastfail status | grep -qx 'others|50-user-test|off'"
rm -f /opt/zapret2/init.d/openwrt/custom.d/50-user-test
$DG fastfail on > /tmp/ff.log 2>&1; rc=$?
check "fastfail: custom.d off and no other script = switched on, the old value kept" "[ $rc = 0 ] && [ \"\$(uci -q get zapret2.config.DISABLE_CUSTOM)\" = 0 ] && [ -f /etc/zapret2-luci/fastfail.custom-was-off ]"
$DG fastfail off > /tmp/ff.log 2>&1
check "fastfail: off puts custom.d back off" "[ \"\$(uci -q get zapret2.config.DISABLE_CUSTOM)\" = 1 ] && [ ! -f /etc/zapret2-luci/fastfail.custom-was-off ] && [ ! -f $FFC ]"
if [ -n "$FFDC" ]; then uci set zapret2.config.DISABLE_CUSTOM=$FFDC; else uci -q delete zapret2.config.DISABLE_CUSTOM; fi; uci commit zapret2
check "fastfail: only its three verbs" "! $DG fastfail 'on;id' >/dev/null 2>&1 && ! $DG fastfail >/dev/null 2>&1"
FFM=/etc/zapret2-luci/fastfail.modes; FFH=/etc/zapret2-luci/fastfail.hold
: > /etc/zapret2-luci/fastfail.byhand
rm -f $FFM $FFH /tmp/zapret2.d/ff.try /tmp/zapret2.d/ff.why /tmp/zapret2-fastfail.stat
$DG fastfail master off > /tmp/ff.log 2>&1; rc=$?
$DG tick > /tmp/fft.log 2>&1
check "watcher master off: kept off by the tick, the mode saved" "[ $rc = 0 ] && grep -q 'the watcher: off' /tmp/ff.log && [ ! -f $FFC ] && grep -q '^\*|off|' $FFM && $DG fastfail status | grep -qx 'default|off'"
$DG fastfail master on > /tmp/ff.log 2>&1; rc=$?
check "watcher master on: started at once when filtered servers are known and nothing is against it" "[ $rc = 0 ] && [ -f $FFC ] && $DG fastfail status | grep -qx 'ff|on' && $DG fastfail status | grep -qx 'default|on' && [ ! -f /tmp/zapret2.d/ff.try ]"
printf '0 0 0 0 12 0 0\n' > /tmp/zapret2-fastfail.stat
$DG tick > /tmp/fft.log 2>&1
check "watcher on: blind = switched off by the tick, held for a week, the status says until when" "[ ! -f $FFC ] && [ \$(( \$(cat $FFH) - \$(date +%s) )) -gt 600000 ] && $DG fastfail status | grep -q '^hold|[0-9]*\$' && $DG fastfail status | grep -qx 'ff|off'"
rm -f /tmp/zapret2-fastfail.stat
$DG tick > /tmp/fft.log 2>&1
check "watcher on: held - the next tick does not start it" "[ ! -f $FFC ] && grep -q 'held off' /tmp/fft.log"
$DG fastfail master on > /tmp/ff.log 2>&1
check "watcher master on again: the hold is dropped, started" "[ -f $FFC ] && [ ! -f $FFH ] && $DG fastfail status | grep -qx 'ff|on'"
$DG fastfail mode others off > /tmp/ff.log 2>&1; $DG tick > /tmp/fft.log 2>&1
check "watcher: the mode of the others set to off stops it at the next tick" "[ ! -f $FFC ] && grep -q 'switched off (mode off)' /tmp/fft.log"
uci set zapret2.config.DISABLE_CUSTOM=1; uci commit zapret2
echo '# a script of the user' > /opt/zapret2/init.d/openwrt/custom.d/50-user-test
$DG fastfail mode others on >/dev/null 2>&1; $DG tick > /tmp/fft.log 2>&1
$DG tick > /tmp/fft2.log 2>&1
check "watcher on: a failed start is not tried again within a day, the status says when it failed" "[ ! -f $FFC ] && grep -q 'could not be switched on' /tmp/fft.log && grep -q 'failed within the last day' /tmp/fft2.log && $DG fastfail status | grep -q '^try|[0-9]*\$'"
rm -f /opt/zapret2/init.d/openwrt/custom.d/50-user-test
if [ -n "$FFDC" ]; then uci set zapret2.config.DISABLE_CUSTOM=$FFDC; else uci -q delete zapret2.config.DISABLE_CUSTOM; fi; uci commit zapret2
at_fake; rm -f /tmp/zapret2.d/ff.try
$DG tick > /tmp/fft.log 2>&1
check "watcher on: not started while a strategy selection runs" "[ ! -f $FFC ] && grep -q 'a strategy selection runs' /tmp/fft.log"
at_unfake
echo $$ > /tmp/zapret2.d/autotune.pid; $LUCI/safe-apply.sh apply 0 sync > /tmp/sa.log 2>&1; rc=$?
check "a pid file left by a selection whose number another process took is not taken for a running selection: the apply goes on, the file is removed" "[ $rc = 0 ] && ! grep -q 'selection is running' /tmp/sa.log && [ ! -f /tmp/zapret2.d/autotune.pid ]"
at_fake; $LUCI/safe-apply.sh apply 0 sync > /tmp/sa.log 2>&1; rc=$?; AF=$([ -f /tmp/zapret2.d/autotune.pid ] && echo kept || echo gone); at_unfake
check "a selection that does run still holds the apply back, its pid file stays" "[ $rc = 13 ] && grep -q 'selection is running' /tmp/sa.log && [ $AF = kept ]"
uci set zapret2.config.FLOWOFFLOAD=software; uci commit zapret2; $LUCI/safe-apply.sh apply 0 sync >/dev/null 2>&1
$DG tick > /tmp/fft.log 2>&1; $DG tick > /tmp/fft2.log 2>&1
check "watcher on: what keeps it from running is looked at once an hour (cached), not started" "[ ! -f $FFC ] && grep -q 'cannot run here: .*FLOWOFFLOAD=software' /tmp/fft2.log && grep -q '|.*FLOWOFFLOAD=software' /tmp/zapret2.d/ff.why"
uci set zapret2.config.FLOWOFFLOAD=none; uci commit zapret2; $LUCI/safe-apply.sh apply 0 sync >/dev/null 2>&1
$DG fastfail master on > /tmp/ff.log 2>&1; rc=$?
check "watcher master on: started at once, the cached reason dropped" "[ $rc = 0 ] && [ -f $FFC ] && [ ! -f /tmp/zapret2.d/ff.why ] && $DG fastfail status | grep -qx 'default|on'"
echo '-- an older copy' >> /etc/zapret2-luci/lua/fastfail.lua; echo '# an older copy' >> $FFC
$DG tick > /tmp/fft.log 2>&1
$DG fastfail refresh > /tmp/ff.log 2>&1; rc=$?
check "watcher: copies older than the package are replaced by the tick (zapret2 restarted once), refresh then changes nothing" "grep -q \"files updated\" /tmp/fft.log && cmp -s /usr/share/zapret2-luci/fastfail.lua /etc/zapret2-luci/lua/fastfail.lua && cmp -s /usr/share/zapret2-luci/fastfail.custom $FFC && [ \"\$(ls -l /etc/zapret2-luci/lua/fastfail.lua | cut -c1-10)\" = '-rw-r--r--' ] && [ $rc = 0 ] && [ ! -s /tmp/ff.log ]"
echo '-- an older copy' >> /etc/zapret2-luci/lua/fastfail.lua
$DG fastfail refresh > /tmp/ff.log 2>&1; rc=$?
check "watcher: refresh (the package's postinst) replaces an older copy" "[ $rc = 0 ] && grep -q 'files updated' /tmp/ff.log && cmp -s /usr/share/zapret2-luci/fastfail.lua /etc/zapret2-luci/lua/fastfail.lua"
rm -f /tmp/zapret2.d/ff.stale; echo '-- an older copy' >> /etc/zapret2-luci/lua/fastfail.lua; at_fake
DIAG_FF_PIDS='echo 111 222' $DG fastfail refresh > /tmp/ff.log 2>&1; rc1=$?; ST1=$(cat /tmp/zapret2.d/ff.stale 2>/dev/null); ST0=$($DG fastfail status | grep -c '^stale|1|111,222|')
DIAG_FF_PIDS='echo 111 222' $DG fastfail refresh > /tmp/ff2.log 2>&1; ST2=$(cut -d'|' -f1 /tmp/zapret2.d/ff.stale 2>/dev/null)
at_unfake; sed -i 's/^1|111,222|[0-9]*|/1|111,222|1|/' /tmp/zapret2.d/ff.stale
DIAG_FF_PIDS='echo 111 222' $DG fastfail refresh > /tmp/ff3.log 2>&1; rc3=$?; ST3=$([ -f /tmp/zapret2.d/ff.stale ] && echo left || echo gone)
echo "    refused restart: rc $rc1, kept '$ST1', status lines $ST0, a second try at once: tries $ST2; later: rc $rc3, the note $ST3"
check "watcher: an update whose restart of zapret2 is refused keeps why (the status shows it), is not tried again within the minute, and is loaded by the next try that works" "[ $rc1 != 0 ] && echo '$ST1' | grep -q '^1|111,222|[0-9]*|rc 13, ERROR: automatic strategy selection' && grep -q 'did not restart (rc 13' /tmp/ff.log && [ '$ST0' = 1 ] && [ '$ST2' = 1 ] && [ $rc3 = 0 ] && [ $ST3 = gone ] && grep -q 'zapret2 restarted' /tmp/ff3.log && cmp -s /usr/share/zapret2-luci/fastfail.lua /etc/zapret2-luci/lua/fastfail.lua"
echo '-- an older copy' >> /etc/zapret2-luci/lua/fastfail.lua; at_fake
DIAG_FF_PIDS='echo 111 222' $DG fastfail refresh > /dev/null 2>&1; ST4=$([ -f /tmp/zapret2.d/ff.stale ] && echo left || echo gone); at_unfake
DIAG_FF_PIDS='echo 333 444' $DG fastfail refresh > /tmp/ff4.log 2>&1; rc4=$?; ST5=$([ -f /tmp/zapret2.d/ff.stale ] && echo left || echo gone)
echo '-- an older copy' >> /etc/zapret2-luci/lua/fastfail.lua; DIAG_FF_PIDS=true $DG fastfail refresh > /tmp/ff5.log 2>&1; ST6=$([ -f /tmp/zapret2.d/ff.stale ] && echo left || echo gone)
check "watcher: when zapret2 was restarted by somebody meanwhile (other processes) the new code is in use and nothing restarts again; an update while zapret2 does not run leaves no note" "[ $ST4 = left ] && [ $rc4 = 0 ] && [ $ST5 = gone ] && ! grep -q restarted /tmp/ff4.log && [ $ST6 = gone ]"
printf '4 4 0 0 6 6\n' > /tmp/zapret2-fastfail.stat; at_fake
DIAG_FF_PIDS='echo 111 222' $DG fastfail refresh > /tmp/ff6.log 2>&1; rc6=$?; ST7=$(cut -d'|' -f1,2 /tmp/zapret2.d/ff.stale 2>/dev/null)
at_unfake; rm -f /tmp/zapret2.d/ff.stale; printf '4 4 0 0 6 6 0\n' > /tmp/zapret2-fastfail.stat
DIAG_FF_PIDS='echo 111 222' $DG fastfail refresh > /tmp/ff7.log 2>&1; rc7=$?; ST8=$([ -f /tmp/zapret2.d/ff.stale ] && echo left || echo gone)
rm -f /tmp/zapret2-fastfail.stat
echo "    counters of an older build: rc $rc6, note '$ST7'; of this build: rc $rc7, note $ST8"
check "watcher: counters written by the code of an older build (no seventh number) = the running watcher is the old one although the files are the new ones: restarted the same way; counters of this build = nothing to do" "[ $rc6 != 0 ] && [ '$ST7' = '1|111,222' ] && grep -q 'did not restart' /tmp/ff6.log && [ $rc7 = 0 ] && [ $ST8 = gone ] && [ ! -s /tmp/ff7.log ]"
$DG fastfail master off > /tmp/ff.log 2>&1; rc=$?
check "watcher master off: stopped at once" "[ $rc = 0 ] && [ ! -f $FFC ] && $DG fastfail status | grep -qx 'ff|off'"
FFS=/etc/zapret2-luci/fastfail.self; fsw=; fss=; [ -f /etc/zapret2-luci/fastfail.winon ] && fsw=1; [ -f /etc/zapret2-luci/fastfail.synon ] && fss=1
rm -f /etc/zapret2-luci/fastfail.winon /etc/zapret2-luci/fastfail.synon /tmp/zapret2.d/ff.night /tmp/zapret2.d/ff.pend; : > /etc/zapret2-luci/skipcache.noopen
rm -f /etc/zapret2-luci/fastfail.byhand $FFS
DIAG_TEST_HOUR=12 $DG tick > /tmp/fft.log 2>&1
check "speed-up: automatic unless switched to by hand - the first minute step takes the four functions (the switches set), the watcher's start waits for the night" "[ -s $FFS ] && [ -f /etc/zapret2-luci/fastfail.winon ] && [ -f /etc/zapret2-luci/fastfail.synon ] && [ ! -f /etc/zapret2-luci/skipcache.noopen ] && [ ! -f $FFC ] && DIAG_TEST_HOUR=12 $DG fastfail status | grep -qx 'default|on' && DIAG_TEST_HOUR=12 $DG fastfail status | grep -qx 'self|on||night'"
: > /etc/zapret2-luci/skipcache.noopen
$DG fastfail self on > /tmp/ff.log 2>&1; rc=$?
check "speed-up automatic: the four functions switched on at once (the watcher started, small window, silent connection, stuck player), the status says so" "[ $rc = 0 ] && [ -f $FFC ] && [ -f /etc/zapret2-luci/fastfail.winon ] && [ -f /etc/zapret2-luci/fastfail.synon ] && [ ! -f /etc/zapret2-luci/skipcache.noopen ] && $DG fastfail status | grep -qx 'self|on||' && $DG fastfail status | grep -qx 'default|on'"
$DG fastfail off > /dev/null 2>&1; echo 1 > $FFS; rm -f /tmp/zapret2.d/ff.night
DIAG_TEST_HOUR=12 $DG tick > /tmp/fft.log 2>&1
check "speed-up automatic: later a start of the watcher (a restart of zapret2) waits for the night, the status says so" "[ ! -f $FFC ] && grep -q 'starts at night' /tmp/fft.log && DIAG_TEST_HOUR=12 $DG fastfail status | grep -qx 'self|on||night'"
DIAG_TEST_HOUR=04 $DG tick > /tmp/fft.log 2>&1
check "speed-up automatic: between 04:00 and 05:00 it starts" "[ -f $FFC ] && [ -s /tmp/zapret2.d/ff.night ]"
$DG fastfail off > /dev/null 2>&1
DIAG_TEST_HOUR=04 $DG tick > /tmp/fft.log 2>&1
check "speed-up automatic: one restart a night at most" "[ ! -f $FFC ] && grep -q 'starts at night' /tmp/fft.log"
rm -f /tmp/zapret2.d/ff.night; DIAG_TEST_HOUR=04 $DG tick > /dev/null 2>&1
rm -f /tmp/zapret2.d/ff.night /etc/zapret2-luci/fastfail.ws109; echo 'off 5 10 5 10 100 10 100 10' > /tmp/zapret2-fastfail.ws
DIAG_TEST_HOUR=12 $DG tick > /tmp/fft.log 2>&1
check "speed-up automatic: window scaling that did not help - its restart is put off to the night (by hand it is done at once)" "[ -f $FFC ] && [ -f /tmp/zapret2.d/ff.pend ] && cmp -s /tmp/zapret2-fastfail.ws /etc/zapret2-luci/fastfail.ws109 && $DG fastfail status | grep -qx 'self|on|pend|'"
DIAG_TEST_HOUR=04 $DG tick > /tmp/fft.log 2>&1
check "speed-up automatic: the put-off restart is done at night, once" "[ ! -f /tmp/zapret2.d/ff.pend ] && [ -s /tmp/zapret2.d/ff.night ] && [ -f $FFC ]"
rm -f /etc/zapret2-luci/skipcache.noopen /etc/zapret2-luci/skipcache.openv /tmp/zapret2.d/sc.openw
DIAG_TEST=1 DIAG_OPEN_CNT='3 2' DIAG_OPEN_WAIT=0 $DG _openjudge; DIAG_TEST=1 DIAG_OPEN_CNT='3 2' DIAG_OPEN_WAIT=0 $DG _openjudge; OJ1=$([ -f /etc/zapret2-luci/skipcache.noopen ] && echo off || echo on)
DIAG_TEST=1 DIAG_OPEN_CNT='3 0' DIAG_OPEN_WAIT=0 $DG _openjudge; OJ2=$([ -f /etc/zapret2-luci/skipcache.noopen ] && echo off || echo on)
DIAG_TEST=1 DIAG_OPEN_CNT='3 0' DIAG_OPEN_WAIT=0 $DG _openjudge; OJ3=$([ -f /etc/zapret2-luci/skipcache.noopen ] && echo off || echo on); OJ4=$(cut -d'|' -f1,3,4 /etc/zapret2-luci/skipcache.openv 2>/dev/null)
DIAG_TEST=1 $DG _openjudge; OJ5=$([ -f /etc/zapret2-luci/skipcache.noopen ] && echo off || echo on)
echo 'off|1|3|0' > /etc/zapret2-luci/skipcache.openv; DIAG_TEST=1 $DG _openjudge; OJ6=$([ -f /etc/zapret2-luci/skipcache.noopen ] && echo off || echo on)
echo "    stuck player, measured: video came $OJ1; none - first look $OJ2, later $OJ3 ($OJ4), kept $OJ5, a week later $OJ6"
check "speed-up, stuck player measured: opened 3 times and video came from the cache = stays on; no video = switched off after a wait (not at the first look), kept off, tested again a week later" "[ '$OJ1' = on ] && [ '$OJ2' = on ] && [ '$OJ3' = off ] && [ '$OJ4' = 'off|3|0' ] && [ '$OJ5' = off ] && [ '$OJ6' = on ]"
rm -f /etc/zapret2-luci/skipcache.noopen /etc/zapret2-luci/skipcache.openv /tmp/zapret2.d/sc.openw
$DG skipcache hide on > /dev/null 2>&1
$DG fastfail item win off > /tmp/ff.log 2>&1; rc=$?
FI1=$($DG fastfail status | grep '^self|'); DIAG_TEST_HOUR=04 $DG tick > /dev/null 2>&1; rm -f /tmp/zapret2.d/ff.night
check "speed-up: in Automatic one function is put by hand (small window off) - it stays so over the minute step, the status names it, the others stay automatic" "[ $rc = 0 ] && grep -qx win /etc/zapret2-luci/fastfail.hand && [ ! -f /etc/zapret2-luci/fastfail.winon ] && [ -f /etc/zapret2-luci/fastfail.synon ] && echo '$FI1' | grep -q '^self|on|.*|win\$'"
check "ending cut handshakes off leaves SYN handling and scaling in place" "$DG fastfail item watcher off && ffc_out > /tmp/independent.log && grep -q ':syn=.*:cut=off' /tmp/independent.log && grep -q ':scaleonly=1:ws=' /tmp/independent.log && $DG fastfail item watcher auto"
$DG fastfail item hide auto > /tmp/ff.log 2>&1; rc=$?
check "speed-up: hiding the names of the cache is one of the automatic functions - given back to the router it is automatic" "[ $rc = 0 ] && grep -qx auto /etc/zapret2-luci/skipcache.hide && grep -qx win /etc/zapret2-luci/fastfail.hand"
$DG fastfail item win auto > /tmp/ff.log 2>&1; rc=$?
check "speed-up: a function given back to the router is taken again (small window on), nothing is left by hand; only the five names and auto/on/off" "[ $rc = 0 ] && [ -f /etc/zapret2-luci/fastfail.winon ] && [ ! -f /etc/zapret2-luci/fastfail.hand ] && ! $DG fastfail item nosuch on >/dev/null 2>&1 && ! $DG fastfail item win 'on;id' >/dev/null 2>&1"
$DG fastfail item hide off > /dev/null 2>&1; $DG fastfail self on > /dev/null 2>&1
check "speed-up: Automatic for all takes back what was set by hand (hiding the names automatic again)" "[ ! -f /etc/zapret2-luci/fastfail.hand ] && grep -qx auto /etc/zapret2-luci/skipcache.hide"
$DG fastfail self off > /tmp/ff.log 2>&1; rc=$?
check "speed-up by hand again: the switches stay as they were, nothing waits for the night; only on and off" "[ $rc = 0 ] && [ ! -f $FFS ] && [ -f /etc/zapret2-luci/fastfail.byhand ] && [ -f $FFC ] && [ -f /etc/zapret2-luci/fastfail.winon ] && $DG fastfail status | grep -qx 'self|off' && ! $DG fastfail self 'on;id' >/dev/null 2>&1 && ! $DG fastfail self >/dev/null 2>&1"
$DG fastfail item syn off > /tmp/ff.log 2>&1; rc=$?; IH=$($DG fastfail status | grep '^self|')
echo "    by hand for all, one function set: rc $rc, $IH"
check "speed-up, by hand for all: setting one function makes it Automatic with every function by hand (nothing switches by itself: the others stay as they were), the one is set" "[ $rc = 0 ] && [ ! -f /etc/zapret2-luci/fastfail.byhand ] && [ ! -f /etc/zapret2-luci/fastfail.synon ] && [ -f /etc/zapret2-luci/fastfail.winon ] && [ -f $FFC ] && [ '$IH' = 'self|on|||open,watcher,win,syn' ]"
$DG fastfail item watcher auto > /tmp/ff.log 2>&1; rc=$?; IH=$($DG fastfail status | grep '^self|')
check "speed-up: one function given back to the router, the others stay by hand" "[ $rc = 0 ] && [ '$IH' = 'self|on|||open,win,syn' ]"
$DG fastfail self off > /dev/null 2>&1; : > /etc/zapret2-luci/fastfail.synon
$DG fastfail master off > /dev/null 2>&1
rm -f /tmp/zapret2-fastfail.ws /etc/zapret2-luci/fastfail.ws109 /tmp/zapret2.d/ff.night; [ -n "$fsw" ] || rm -f /etc/zapret2-luci/fastfail.winon; [ -n "$fss" ] || rm -f /etc/zapret2-luci/fastfail.synon
check "watcher master: only on and off" "! $DG fastfail master 'on;id' >/dev/null 2>&1 && ! $DG fastfail master >/dev/null 2>&1 && ! $DG fastfail master auto >/dev/null 2>&1"
rm -f $FFM $FFH /tmp/zapret2.d/ff.try /tmp/zapret2.d/ff.why /tmp/fft.log /tmp/fft2.log
$DG load > /tmp/ld.log 2>&1; rc=$?
sed 's/^/    /' /tmp/ld.log
check "load: the load average, CPU busy and cores, memory" "[ $rc = 0 ] && grep -qE '^load\|[0-9.]+\|[0-9.]+\|[0-9.]+\$' /tmp/ld.log && grep -qE '^cpu\|[0-9]+\|[0-9]+\$' /tmp/ld.log && grep -qE '^mem\|[0-9]+\|[0-9]+\$' /tmp/ld.log"
rm -f /tmp/ld.log
rm -f /etc/zapret2-luci/fastfail.nets /tmp/ff.log

$DG watch-set 1 '17 * * * *' at1.test,at2.test > /tmp/ws.log 2>&1
check "scheduled check: saved, cron task added" "grep -q saved /tmp/ws.log && grep -q '^17 \* \* \* \* $LUCI/diag.sh watch .*# zapret2-luci-watch\$' /etc/crontabs/root"
DIAG_TMO=2 $DG watch > /tmp/ww.log 2>&1; rc=$?
sed 's/^/    /' /tmp/ww.log | cut -c1-120; sed 's/^/    /' /tmp/zapret2.d/watch.state | cut -c1-80
check "scheduled check: result kept, change logged" "[ $rc = 0 ] && head -n 1 /tmp/zapret2.d/watch.state | grep -qE '^[0-9]+\|[0-9]+\|2\$' && grep -q '^at1.test|' /tmp/zapret2.d/watch.state && [ \$(wc -l < /etc/zapret2-luci/watch.log) = 1 ]"
DIAG_TMO=2 $DG watch >/dev/null 2>&1
check "scheduled check: the same result is not logged again" "[ \$(wc -l < /etc/zapret2-luci/watch.log) = 1 ]"
check "scheduled check: status for the page" "$DG watch-status | grep -q '^#cfg|1|17 \* \* \* \*|at1.test,at2.test\$' && $DG watch-status | grep -q '^#state|at2.test|'"
check "scheduled check: shown in the service status" "$LUCI/status-info.sh | grep -qE '^WATCH=[0-9]+ [0-9]+ 2'"
check "scheduled check: bad input refused" "! $DG watch-set 1 'rm -rf' - >/dev/null 2>&1 && ! $DG watch-set 1 '17 * * * *' 'a.test;id' >/dev/null 2>&1 && ! $DG watch-set 2 '17 * * * *' - >/dev/null 2>&1"
$DG watch-set 0 '17 * * * *' - >/dev/null 2>&1
check "scheduled check: off removes the cron task" "! grep -q zapret2-luci-watch /etc/crontabs/root"
$DG watch-status | grep '^#hist' | sed 's/^/    /'
check "scheduled check: a line per day with the checks, the sites and the video servers that got through" "$DG watch-status | grep -qE '^#hist\\|[0-9]{4}-[0-9]{2}-[0-9]{2}\\|2\\|[0-2]\\|2\\|0\\|6\\|0\$'"
rm -f /tmp/zapret2.d/watch.state /etc/zapret2-luci/watch.log /tmp/zapret2.d/watch.hist /tmp/zapret2.d/yt-nodes /tmp/zapret2.d/yt-isp /tmp/yt.log /tmp/yt2.log
rm -rf /tmp/ytfx; cp /tmp/hosts.yt /etc/hosts

uci add_list zapret2.config.DEV_EXCLUDE=192.168.1.50; uci add_list zapret2.config.DEV_EXCLUDE=aa:bb:cc:dd:ee:ff
uci add_list zapret2.config.DEV_EXCLUDE='bogus;id'; uci add_list zapret2.config.DEV_EXCLUDE=fd00::50; uci add_list zapret2.config.DEV_EXCLUDE=192.168.1.300
uci add_list zapret2.config.DEV_EXCLUDE=0A-1B-2C-3D-4E-5F
uci commit zapret2
$DV apply > /tmp/dv.log 2>&1; rc=$?
sed 's/^/    /' /tmp/dv.log | cut -c1-120
nft list table inet zapret2_luci_dev > /tmp/dv.nft 2>&1
grep 'saddr' /tmp/dv.nft | sed 's/^[[:space:]]*/    /'
check "devices: table built, a bad entry skipped with a warning" "[ $rc = 0 ] && grep -q 'applied' /tmp/dv.log && grep -q 'WARNING.*bogus' /tmp/dv.log && grep -q 'WARNING.*192.168.1.300' /tmp/dv.log"
check "devices: excluded ones get zapret2's own mark (IPv4, IPv6, MAC)" "grep -q 'ip saddr @ex4 meta mark set meta mark | 0x40000000' /tmp/dv.nft && grep -q 'ip6 saddr @ex6 meta mark set meta mark | 0x40000000' /tmp/dv.nft && grep -q 'ether saddr @exm meta mark set meta mark | 0x40000000' /tmp/dv.nft && grep -q '192.168.1.50' /tmp/dv.nft"
check "devices: the replies of an excluded device get the mark before zapret2 queues them (prerouting, by the connection bit)" "[ \$(grep -c 'meta mark set meta mark | 0x40000000 ct mark set ct mark | 0x01000000' /tmp/dv.nft) = 3 ] && grep -q 'type filter hook prerouting priority mangle' /tmp/dv.nft && grep -q 'ct mark & 0x01000000 != 0x00000000 meta mark set meta mark | 0x40000000' /tmp/dv.nft"
check "devices: a MAC written the Windows way (0A-1B-2C-3D-4E-5F) is taken, as nft wants it" "grep -q '0a:1b:2c:3d:4e:5f' /tmp/dv.nft && ! grep -q 'WARNING.*0A-1B' /tmp/dv.log"
DVT=/tmp/dv-hosts; rm -rf $DVT; mkdir -p $DVT/hosts
printf 'default via 10.0.0.1 dev eth1 proto static
default via fe80::1 dev eth1 proto static metric 512
' > $DVT/route
cat > $DVT/neigh <<'EOF'
192.168.1.20 dev br-lan lladdr 62:1f:17:76:9b:4c used 0/0/0 probes 1 STALE
fd6e:f9d3:f1c2:0:601f:17ff:fe76:9b4c dev br-lan lladdr 62:1f:17:76:9b:4c ref 1 used 0/0/0 probes 4 REACHABLE
fe80::601f:17ff:fe76:9b4c dev br-lan lladdr 62:1f:17:76:9b:4c REACHABLE
2a00:1:2::77 dev br-lan lladdr AA:BB:CC:00:11:22 REACHABLE
10.0.0.1 dev eth1 lladdr 52:56:00:00:00:02 REACHABLE
192.168.1.99 dev br-lan FAILED
EOF
cat > $DVT/dhcp <<'EOF'
dhcp.@dnsmasq[0]=dnsmasq
dhcp.@dnsmasq[0].leasefile='/tmp/dhcp.leases'
dhcp.@host[0]=host
dhcp.@host[0].name='tv-box'
dhcp.@host[0].mac='de:ad:be:ef:00:01' 'de:ad:be:ef:00:02'
dhcp.@host[0].ip='192.168.1.5'
EOF
printf '1763200000 62:1f:17:76:9b:4c 192.168.1.20 my-pc 01:62
1763200000 02:00:00:00:00:30 192.168.1.30 * *
duid 00:01:00:01:aa
1763200000 1234 fd00::5 phone 000100
' > $DVT/leases
printf '2a00:1:2::77 laptop6
' > $DVT/hosts/odhcpd
DEV_TEST_DIR=$DVT $DV hosts > /tmp/dv-h.txt 2>&1
sed 's/^/    /' /tmp/dv-h.txt
check "devices: picker lists a device by name with its IPv4 and IPv6 (no link-local), on the network now" "grep -qx 'host|62:1f:17:76:9b:4c|my-pc|192.168.1.20|fd6e:f9d3:f1c2:0:601f:17ff:fe76:9b4c|1' /tmp/dv-h.txt"
check "devices: picker - a static lease with two MACs, offline; a name from the hosts files; no WAN neighbour, no failed entry, no DHCPv6 line" "grep -qx 'host|de:ad:be:ef:00:01|tv-box|192.168.1.5||0' /tmp/dv-h.txt && grep -qx 'host|de:ad:be:ef:00:02|tv-box|192.168.1.5||0' /tmp/dv-h.txt && grep -qx 'host|aa:bb:cc:00:11:22|laptop6||2a00:1:2::77|1' /tmp/dv-h.txt && grep -qx 'host|02:00:00:00:00:30||192.168.1.30||0' /tmp/dv-h.txt && ! grep -qE '52:56:00|192.168.1.99|fd00::5' /tmp/dv-h.txt && [ \$(wc -l < /tmp/dv-h.txt) = 5 ]"
check "devices: picker - the devices on the network first" "head -n 2 /tmp/dv-h.txt | grep -q '|1\$' && sed -n 2p /tmp/dv-h.txt | grep -q '|1\$' && ! tail -n 3 /tmp/dv-h.txt | grep -q '|1\$'"
check "devices: picker runs on the real system too (no fixture)" "$DV hosts > /tmp/dv-h2.txt 2>&1; ! grep -qvE '^host\|' /tmp/dv-h2.txt"
rm -rf $DVT
DEV_TEST_NOW=1000 $DV pause 6A-7B-8C-9D-0E-1F 30 > /tmp/dv-pz.log 2>&1; rc=$?
nft list table inet zapret2_luci_dev > /tmp/dv-pz.nft 2>&1
check "devices: pause - the device is left alone at once (nft), nothing written to the settings" "[ $rc = 0 ] && grep -q '6a:7b:8c:9d:0e:1f' /tmp/dv-pz.nft && grep -q 'left alone for 30 minutes' /tmp/dv-pz.log && ! uci -q get zapret2.config.DEV_EXCLUDE | grep -qi '6a:7b'"
check "devices: pause - shown with the time left" "DEV_TEST_NOW=1600 $DV status | grep -qx 'pause|6a:7b:8c:9d:0e:1f|2800|1200'"
check "devices: pause - bad input refused" "! $DV pause 'x;id' 30 >/dev/null 2>&1 && ! $DV pause 6a:7b:8c:9d:0e:1f 0 >/dev/null 2>&1 && ! $DV pause 6a:7b:8c:9d:0e:1f 5000 >/dev/null 2>&1 && ! $DV pause 6a:7b:8c:9d:0e:1f '1;id' >/dev/null 2>&1"
DEV_TEST_NOW=2801 $DV apply >/dev/null 2>&1
check "devices: pause - over when its time is up: the next apply takes the device back" "! nft list table inet zapret2_luci_dev 2>/dev/null | grep -q '6a:7b:8c:9d:0e:1f' && [ ! -s /tmp/zapret2.d/dev-pause ] && ! DEV_TEST_NOW=2801 $DV status | grep -q '^pause'"
DEV_TEST_NOW=1000 $DV pause 192.168.1.77 10 >/dev/null 2>&1; DEV_TEST_NOW=1000 $DV resume 192.168.1.77 > /tmp/dv-pz.log 2>&1
check "devices: resume ends a pause at once" "grep -q 'handles it again' /tmp/dv-pz.log && ! nft list table inet zapret2_luci_dev 2>/dev/null | grep -q '192.168.1.77' && [ ! -s /tmp/zapret2.d/dev-pause ]"
check "devices: forward hook before zapret2's rules, nothing else touched" "grep -q 'type filter hook forward priority mangle' /tmp/dv.nft && [ \$(nft list tables | grep -c zapret2_luci_dev) = 1 ]"
uci set zapret2.config.NFQWS2_OPT="$ATOPT"; uci commit zapret2; $LUCI/safe-apply.sh apply 0 sync >/dev/null 2>&1
S1='--payload=tls_client_hello --lua-desync=fake:blob=fake_default_tls:repeats=2'
S2='--payload=tls_client_hello --lua-desync=multisplit:pos=2'
$DV set 192.168.1.64/28 own "$S1" > /tmp/dv-s.log 2>&1; rc1=$?
$DV set 11:22:33:44:55:66 own "$S1" >> /tmp/dv-s.log 2>&1; rc2=$?
$DV set AA-BB-CC-00-00-02 own "$S2" >> /tmp/dv-s.log 2>&1; rc3=$?
sed 's/^/    /' /tmp/dv-s.log | cut -c1-150
nft list table inet zapret2_luci_dev > /tmp/dv.nft 2>&1
grep 'saddr' /tmp/dv.nft | sed 's/^[[:space:]]*/    /'
cfg_opt() { ( . /opt/zapret2/config; printf '%s\n' "$NFQWS2_OPT" ); }
cfg_opt | tr ' ' '\n' | grep -nE '^--name=|^--filter-mark=|^--new' | tr '\n' ' ' | cut -c1-300 | sed 's/^/    /'; echo
check "own strategy: set at once for an address, a subnet and a MAC; nothing of it in NFQWS2_OPT of the settings" "[ $rc1 = 0 ] && [ $rc2 = 0 ] && [ $rc3 = 0 ] && uci -q show zapret2.config.DEV_STRAT | grep -qF '192.168.1.64/28|$S1' && uci -q show zapret2.config.DEV_STRAT | grep -qF 'aa:bb:cc:00:00:02|$S2' && ! uci -q get zapret2.config.NFQWS2_OPT | grep -q 'filter-mark' && [ \"\$(uci -q get zapret2.config.NFQWS2_OPT)\" = \"\$ATOPT\" ]"
check "own strategy: the config zapret2 reads has a profile per strategy - the filters of the general TLS profile, the device's strategy, its mark - in front of that profile, after the earlier ones" "cfg_opt | tr ' ' '\\n' | grep -E '^--name=' | tr '\\n' ' ' | grep -q '^--name=google_tls --name=dev1 --name=dev2 --name=quic --name=discord_tls \$' && cfg_opt | grep -qF -- '--name=dev1 --filter-mark=0x04000000/0x07000000 --filter-tcp=443 --filter-l7=tls --hostlist-exclude=/opt/zapret2/ipset/zapret-hosts-user-exclude.txt $S1 --new' && cfg_opt | grep -qF -- '--name=dev2 --filter-mark=0x05000000/0x07000000 --filter-tcp=443 --filter-l7=tls --hostlist-exclude=/opt/zapret2/ipset/zapret-hosts-user-exclude.txt $S2 --new' && ( . $LUCI/comfunc.sh; cfg_opt | opt_new_check )"
check "own strategy: the devices of a strategy get its mark (IPv4 subnet and MAC share the first, the other MAC the second)" "grep -q 'ip saddr @gr1_4 meta mark set meta mark | 0x04000000' /tmp/dv.nft && grep -q 'ether saddr @gr1_m meta mark set meta mark | 0x04000000' /tmp/dv.nft && grep -q 'ether saddr @gr2_m meta mark set meta mark | 0x05000000' /tmp/dv.nft && grep -q '192.168.1.64/28' /tmp/dv.nft && grep -q '11:22:33:44:55:66' /tmp/dv.nft && grep -q 'aa:bb:cc:00:00:02' /tmp/dv.nft"
check "own strategy: the status names each device with its mode and the number and text of its strategy" "$DV status | grep -qxF 'own|192.168.1.64/28|1|$S1' && $DV status | grep -qxF 'own|aa:bb:cc:00:00:02|2|$S2' && $DV status | grep -qx 'exclude|192.168.1.50'"
SUMD=$(cfgsum); OPTD=$(uci -q show zapret2.config.DEV_STRAT)
$DV set 192.168.1.80 own '--filter-tcp=80 --lua-desync=multisplit' > /tmp/dv-b.log 2>&1; b1=$?
$DV set 192.168.1.80 own '--payload=tls_client_hello --new --lua-desync=multisplit' >> /tmp/dv-b.log 2>&1; b2=$?
$DV set 192.168.1.80 own '--lua-desync=multisplit;id' >> /tmp/dv-b.log 2>&1; b3=$?
$DV set 192.168.1.80 own '--payload=tls_client_hello --lua-desync=nosuchfunction:x=1' >> /tmp/dv-b.log 2>&1; b4=$?
$DV set 'x;id' own "$S1" >> /tmp/dv-b.log 2>&1; b5=$?
$DV set 192.168.1.80 sometimes >> /tmp/dv-b.log 2>&1; b6=$?
sed 's/^/    /' /tmp/dv-b.log | cut -c1-150
check "own strategy: refused - a filter or --new in it, shell text, a function nfqws2 does not have (the settings left as they were), a bad device, a mode nobody knows" "[ $b1 != 0 ] && [ $b2 != 0 ] && [ $b3 != 0 ] && [ $b4 != 0 ] && [ $b5 != 0 ] && [ $b6 != 0 ] && [ \"\$(uci -q show zapret2.config.DEV_STRAT)\" = \"\$OPTD\" ] && [ \"\$(cfgsum)\" = \"$SUMD\" ] && ! uci -q show zapret2.config.DEV_STRAT | grep -q 192.168.1.80"
$DV set 192.168.1.81 own '--payload=tls_client_hello --lua-desync=multisplit:pos=3' >/dev/null 2>&1; l1=$?
$DV set 192.168.1.82 own '--payload=tls_client_hello --lua-desync=multisplit:pos=4' >/dev/null 2>&1; l2=$?
$DV set 192.168.1.83 own '--payload=tls_client_hello --lua-desync=multisplit:pos=5' > /tmp/dv-l.log 2>&1; l3=$?
$DV set 192.168.1.84 own "$S2" >/dev/null 2>&1; l4=$?
check "own strategy: 4 different strategies at most (a fifth refused, said why), any number of devices for one of them" "[ $l1 = 0 ] && [ $l2 = 0 ] && [ $l3 != 0 ] && grep -q '4 different' /tmp/dv-l.log && [ $l4 = 0 ] && cfg_opt | grep -q -- '--name=dev4 --filter-mark=0x07000000/0x07000000' && ! cfg_opt | grep -q 'name=dev5'"
$DV set 192.168.1.82 exclude > /tmp/dv-m.log 2>&1; m1=$?
$DV set 192.168.1.81 default >> /tmp/dv-m.log 2>&1; m2=$?
$DV set 192.168.1.84 default >> /tmp/dv-m.log 2>&1; m3=$?
check "own strategy: a device moved to 'without bypass' and back to 'like the others' - out of the strategies, its strategy gone with its last device" "[ $m1 = 0 ] && [ $m2 = 0 ] && [ $m3 = 0 ] && uci -q get zapret2.config.DEV_EXCLUDE | grep -q 192.168.1.82 && ! uci -q show zapret2.config.DEV_STRAT | grep -qE '192.168.1.8[124]' && ! cfg_opt | grep -q 'pos=3' && ! cfg_opt | grep -q 'pos=4' && ! cfg_opt | grep -q 'name=dev4' && $DV status | grep -qx 'exclude|192.168.1.82'"
check "own strategy: the device profiles are not offered to Autotune (they are not in NFQWS2_OPT); the profiles it offers still are" "$AT actions | grep -qx 'tls|--payload=tls_client_hello --lua-desync=fakedsplit:pos=midsld:tcp_md5' && ! $AT profiles | grep -q 'filter-mark' && ! $AT actions | grep -q 'filter-mark'"
rm -f /tmp/zapret2.d/at.*.res
printf '%s\n' '#sites|tls|3|3|x' 'tls|3|3|90|blockcheck|--payload=tls_client_hello --lua-desync=multisplit:pos=1' 'tls|6|6|120|catalog|--payload=tls_client_hello  --lua-desync=multisplit:pos=1' 'tls|2|6|300|catalog|--payload=tls_client_hello --lua-desync=hostfakesplit' 'quic|3|3|80|builtin|--payload=quic_initial --lua-desync=fake:blob=fake_default_quic' 'tls|6|6|50|catalog|--payload=tls_client_hello --lua-desync=multisplit:pos=2' 'tls|5|5|200|catalog|--payload=tls_client_hello --lua-desync=multidisorder:pos=1' '#confirmed|tls|--payload=tls_client_hello --lua-desync=multidisorder:pos=1' 'tls|6|6|40|current|--payload=tls_client_hello   --lua-desync=fakedsplit:pos=midsld:tcp_md5' 'google|4|4|70|catalog|--payload=tls_client_hello --lua-desync=multisplit:pos=3' 'vtls|3|3|20|catalog|--payload=tls_client_hello --lua-desync=multisplit:pos=8' 'p4|2|2|60|catalog|--payload=tls_client_hello --lua-desync=multisplit:pos=9' 'quic|2|2|10|catalog|--payload=tls_client_hello --lua-desync=multisplit:pos=1' 'voice|2|2|10|catalog|--payload=stun --lua-desync=fake:blob=0x00' > /tmp/zapret2.d/at.autotune.res
printf '%s\n' 'tls|9|9|30|catalog|--payload=tls_client_hello --lua-desync=multisplit:pos=2' > /tmp/zapret2.d/at.catalog.res
$DV strats > /tmp/dv-st.log 2>&1
sed 's/^/    /' /tmp/dv-st.log | cut -c1-150
printf '%s\n' 'cur|--payload=tls_client_hello --lua-desync=fakedsplit:pos=midsld:tcp_md5' 'curp|google|--payload=tls_client_hello --lua-desync=multidisorder:pos=1,midsld' 'curp|quic|--payload=quic_initial --lua-desync=fake:blob=fake_default_quic:repeats=6' 'found|autotune|5/5|200|1|tls|--payload=tls_client_hello --lua-desync=multidisorder:pos=1' 'found|catalog|9/9|30|0|tls|--payload=tls_client_hello --lua-desync=multisplit:pos=2' 'found|autotune|6/6|50|0|tls|--payload=tls_client_hello --lua-desync=multisplit:pos=2' 'found|autotune|6/6|120|0|tls|--payload=tls_client_hello --lua-desync=multisplit:pos=1' 'found|autotune|4/4|70|0|google|--payload=tls_client_hello --lua-desync=multisplit:pos=3' 'found|autotune|3/3|80|0|quic|--payload=quic_initial --lua-desync=fake:blob=fake_default_quic' 'found|autotune|2/2|60|0|p4|--payload=tls_client_hello --lua-desync=multisplit:pos=9' 'found|autotune|2/6|300|0|tls|--payload=tls_client_hello --lua-desync=hostfakesplit' > /tmp/dv-st.want
check "own strategy: offered - the strategies everybody has (general TLS, Google, QUIC), then every strategy the last runs opened something with, with the profile it was found for (general, Google, own, QUIC; not the voice ones): the ones that passed the final checks first, then the ones that opened every attempt, then more attempts, then faster; each once per run and profile whatever the spaces, the one everybody has not repeated" "cmp -s /tmp/dv-st.log /tmp/dv-st.want"
rm -f /tmp/zapret2.d/at.catalog.res
Q1='--payload=quic_initial --lua-desync=fake:blob=fake_default_quic:repeats=3'
uci -q delete zapret2.config.DEV_STRAT; uci -q delete zapret2.config.DEV_EXCLUDE; uci commit zapret2
$DV set 192.168.1.99 own "quic=$Q1;tls=$S2;google=$S1" > /tmp/dv-mp.log 2>&1; mp1=$?
$DV set 192.168.1.98 own "tls=$S2" >> /tmp/dv-mp.log 2>&1; mp2=$?
$DV set 192.168.1.97 own "quic=$Q1" >> /tmp/dv-mp.log 2>&1; mp3=$?
cfg_opt | tr ' ' '\n' | grep -E '^--name=|^--filter-mark=' | tr '\n' ' ' | cut -c1-400 | sed 's/^/    /'; echo
uci -q show zapret2.config.DEV_STRAT | cut -c1-300 | sed 's/^/    /'
MPN=$( cfg_opt | tr ' ' '\n' | grep -E '^--name=' | tr '\n' ' ' )
check "device profiles: a strategy per profile - a copy of the Google, the general TLS and the QUIC profile with the device's mark, each in front of its own; kept as google=..;tls=..;quic=.. whatever the order typed, a TLS-only one as before" "[ $mp1 = 0 ] && [ $mp2 = 0 ] && [ $mp3 = 0 ] && [ \"\$MPN\" = '--name=dev1_google --name=google_tls --name=dev1 --name=dev2 --name=dev1_quic --name=dev3_quic --name=quic --name=discord_tls ' ] && uci -q show zapret2.config.DEV_STRAT | grep -qF \"192.168.1.99|google=$S1;tls=$S2;quic=$Q1\" && uci -q show zapret2.config.DEV_STRAT | grep -qF \"192.168.1.98|$S2\" && cfg_opt | grep -q -- '--name=dev1_quic --filter-mark=0x04000000/0x07000000 --filter-udp=443 --filter-l7=quic --payload=quic_initial --lua-desync=fake:blob=fake_default_quic:repeats=3' && cfg_opt | grep -q -- '--name=dev1_google --filter-mark=0x04000000/0x07000000 --filter-tcp=443 --filter-l7=tls --hostlist=/opt/zapret2/ipset/zapret-hosts-google.txt --payload=tls_client_hello --lua-desync=fake:blob=fake_default_tls:repeats=2' && ! uci -q get zapret2.config.NFQWS2_OPT | grep -q 'name=dev'"
$DV preview "quic=$Q1;google=$S1" > /tmp/dv-pv.log 2>&1; pv1=$?
sed 's/^/    /' /tmp/dv-pv.log | cut -c1-170
check "device profiles: preview - the profiles a device would get, with the mark of the next free strategy" "[ $pv1 = 0 ] && [ \$(grep -c . /tmp/dv-pv.log) = 2 ] && sed -n 1p /tmp/dv-pv.log | grep -q '^--name=dev4_google --filter-mark=0x07000000/0x07000000 .*repeats=2\$' && sed -n 2p /tmp/dv-pv.log | grep -q '^--name=dev4_quic --filter-mark=0x07000000/0x07000000 --filter-udp=443 --filter-l7=quic .*repeats=3\$' && $DV preview \"tls=$S2\" | grep -q '^--name=dev2 --filter-mark=0x05000000/'"
$DV set 192.168.1.96 own "voice=$S2" > /dev/null 2>&1; mb1=$?
$DV set 192.168.1.96 own "tls=$S2;tls=$S1" > /dev/null 2>&1; mb2=$?
$DV set 192.168.1.96 own "quic=--filter-udp=443 --lua-desync=fake" > /dev/null 2>&1; mb3=$?
$DV set 192.168.1.96 own "quic=" > /dev/null 2>&1; mb4=$?
$DV preview "tls=$S2;x" > /dev/null 2>&1; mb5=$?
check "device profiles: refused - a profile nobody knows, the same profile twice, a filter in a strategy, an empty one; the devices left as they were" "[ $mb1 != 0 ] && [ $mb2 != 0 ] && [ $mb3 != 0 ] && [ $mb4 != 0 ] && [ $mb5 != 0 ] && ! uci -q show zapret2.config.DEV_STRAT | grep -q 192.168.1.96"
$DV status > /tmp/dv-ms.log 2>&1
check "device profiles: the status names each device with its profiles; back to 'like the others' removes them" "grep -qxF \"own|192.168.1.99|1|google=$S1;tls=$S2;quic=$Q1\" /tmp/dv-ms.log && grep -qxF \"own|192.168.1.97|3|quic=$Q1\" /tmp/dv-ms.log && $DV set 192.168.1.99 default >/dev/null 2>&1 && $DV set 192.168.1.98 default >/dev/null 2>&1 && $DV set 192.168.1.97 default >/dev/null 2>&1 && ! cfg_opt | grep -q 'name=dev' && [ -z \"\$(uci -q get zapret2.config.DEV_STRAT)\" ]"
rm -f /tmp/zapret2.d/at.autotune.res
uci -q delete zapret2.config.DEV_STRAT; uci -q delete zapret2.config.DEV_EXCLUDE
uci add_list zapret2.config.DEV_GROUP=192.168.1.70
uci set zapret2.config.NFQWS2_OPT="--name=devices_tls --filter-mark=0x04000000/0x04000000 --filter-tcp=443 --filter-l7=tls --payload=tls_client_hello --lua-desync=multidisorder:pos=1,midsld --new
--name=devices_quic --filter-mark=0x04000000/0x04000000 --filter-udp=443 --filter-l7=quic --payload=quic_initial --lua-desync=fake:blob=fake_default_quic:repeats=6 --new
$ATOPT"; uci commit zapret2
$DV migrate > /tmp/dv-mg.log 2>&1; rc=$?
sed 's/^/    /' /tmp/dv-mg.log | cut -c1-150
check "own strategy: an older group is taken over - each device with the strategy of its profile, the marked profiles out of NFQWS2_OPT, DEV_GROUP gone; twice = once" "[ $rc = 0 ] && uci -q show zapret2.config.DEV_STRAT | grep -qF '192.168.1.70|--payload=tls_client_hello --lua-desync=multidisorder:pos=1,midsld' && ! uci -q get zapret2.config.NFQWS2_OPT | grep -q 'filter-mark' && uci -q get zapret2.config.NFQWS2_OPT | grep -q 'name=google_tls' && ! uci -q get zapret2.config.DEV_GROUP >/dev/null && $DV migrate >/dev/null 2>&1 && [ \$(uci -q show zapret2.config.DEV_STRAT | grep -o '192.168.1.70' | wc -l) = 1 ] && ( . $LUCI/comfunc.sh; uci -q get zapret2.config.NFQWS2_OPT | opt_new_check )"
uci -q delete zapret2.config.DEV_EXCLUDE; uci -q delete zapret2.config.DEV_STRAT; uci -q delete zapret2.config.DEV_GROUP
uci -q delete zapret2.config.DEV_EXCLUDE; uci -q delete zapret2.config.DEV_GROUP
uci set zapret2.config.NFQWS2_OPT="$ATOPT"; uci commit zapret2
$LUCI/safe-apply.sh apply 0 sync >/dev/null 2>&1
check "devices: no entries, no table" "! nft list table inet zapret2_luci_dev >/dev/null 2>&1 && $DV status | grep -q '^table|off\$'"
check "devices: hotplug hook shipped" "grep -q 'devices.sh apply' /etc/hotplug.d/iface/91-zapret2-luci"

uci set zapret2.config.DISABLE_CUSTOM=1; uci commit zapret2
$LUCI/customd.sh preset on 50-stun4all > /tmp/pr.log 2>&1; rc=$?
check "preset on: script in custom.d, custom.d scripts switched on, config applied" "[ $rc = 0 ] && cmp -s /opt/zapret2/init.d/custom.d.examples.linux/50-stun4all $CD/50-stun4all && [ \"\$(uci -q get zapret2.config.DISABLE_CUSTOM)\" = 0 ] && grep -q '^DISABLE_CUSTOM=0' /opt/zapret2/config"
$LUCI/customd.sh preset off 50-stun4all > /tmp/pr2.log 2>&1; rc=$?
check "preset off: script removed" "[ $rc = 0 ] && [ ! -e $CD/50-stun4all ]"
check "preset: unknown name refused" "! $LUCI/customd.sh preset on ../../etc/passwd >/dev/null 2>&1"
check "every preset of the page exists upstream" "for n in 50-stun4all 50-discord-media 50-quic4all 50-wg4all; do [ -f /opt/zapret2/init.d/custom.d.examples.linux/\$n ] || exit 1; done"

uci set zapret2.config.MODE_FILTER=hostlist
uci set zapret2.config.NFQWS2_OPT="--lua-init=@/etc/zapret2-luci/lua/z2k-preflight.lua --ipcache-hostname=1

--name=gv_preflight_mark --filter-mark=0x02000000/0x02000000 --filter-l7=unknown --in-range=a --out-range=a --payload=all --lua-desync=z2k_preflight:pos=none:pieces=1:keepts:sni=www.google.com:timeout=4 --new

--name=gv_preflight_name --filter-tcp=443 --hostlist=/etc/zapret2-luci/gv/googlevideo.txt --ipset=/etc/zapret2-luci/gv/google-nets.txt --filter-l7=unknown --in-range=a --out-range=a --payload=all --lua-desync=z2k_preflight:pos=none:pieces=1:keepts:sni=www.google.com:timeout=4 --new

$ATOPT"
uci set zapret2.config.GV_NOQUIC=1; uci commit zapret2
mkdir -p /etc/zapret2-luci/lua /etc/zapret2-luci/gv /tmp/dnsmasq.d
echo '-- left by an older build' > /etc/zapret2-luci/lua/z2k-preflight.lua; echo googlevideo.com > /etc/zapret2-luci/gv/googlevideo.txt
echo 'nftset=/googlevideo.com/4#inet#zapret2_luci_gv#gvdns4' > /tmp/dnsmasq.d/zapret2-gv.conf
nft -f - <<'EOF' 2>/dev/null
table inet zapret2_luci_gv {
	set gvdns4 { type ipv4_addr; flags timeout; }
	chain gvmark { type filter hook forward priority mangle; policy accept; }
}
EOF
LIBF=/proc/sys/net/netfilter/nf_conntrack_tcp_be_liberal
echo 1 > $LIBF 2>/dev/null; echo 0 > /tmp/zapret2.d/gv.liberal; echo stamp > /tmp/zapret2.d/gv.in
$LUCI/gv-cleanup.sh > /tmp/gvc.log 2>&1; rc=$?
cut -c1-120 /tmp/gvc.log | sed 's/^/    /'
check "gv-cleanup: the preflight profiles and their globals leave NFQWS2_OPT (UCI and the config), the user's profiles stay" "[ $rc = 0 ] && ! uci -q get zapret2.config.NFQWS2_OPT | grep -qE 'z2k|gv_preflight|ipcache' && ! grep -qE 'z2k|gv_preflight|ipcache' /opt/zapret2/config && [ \"\$(uci -q get zapret2.config.NFQWS2_OPT | tr -s ' \\n' '  ' | sed 's/^ //; s/ \$//')\" = \"\$(printf '%s' \"\$ATOPT\" | tr -s ' \\n' '  ')\" ]"
check "gv-cleanup: nft table, dnsmasq drop-in, GV_NOQUIC, the Lua and /etc/zapret2-luci/gv, the stamps are gone" "! nft list table inet zapret2_luci_gv >/dev/null 2>&1 && [ ! -e /tmp/dnsmasq.d/zapret2-gv.conf ] && ! uci -q get zapret2.config.GV_NOQUIC >/dev/null && [ ! -e /etc/zapret2-luci/lua/z2k-preflight.lua ] && [ ! -e /etc/zapret2-luci/gv ] && ! ls /tmp/zapret2.d/gv.* >/dev/null 2>&1"
check "gv-cleanup: liberal conntrack tracking back to what it was before an older build turned it on" "[ \"\$(cat $LIBF)\" = 0 ]"
$LUCI/gv-cleanup.sh > /tmp/gvc2.log 2>&1; rc=$?
check "gv-cleanup: nothing left to do = no output, rc 0" "[ $rc = 0 ] && [ ! -s /tmp/gvc2.log ]"
check "the preflight is gone from the package (gvprobe.sh, gv/, the ACL, the hotplug script)" "[ ! -e $LUCI/gvprobe.sh ] && [ ! -e $LUCI/gv ] && ! grep -q gvprobe /usr/share/rpcd/acl.d/luci-app-zapret2.json && ! grep -q gvprobe /etc/hotplug.d/iface/91-zapret2-luci"
uci set zapret2.config.NFQWS2_OPT="$ATOPT"; uci commit zapret2; $LUCI/safe-apply.sh apply 0 sync >/dev/null 2>&1

check "Russian translation shipped" "[ -s /usr/lib/lua/luci/i18n/zapret2.ru.lmo ]"
}

sec_24()
{
echo
echo "================ [t+$(( $(date +%s) - T0 ))s] 24. curl with HTTP/3 (curl-h3.sh) ================"
fx_env
big=$( awk 'BEGIN { for (i = 1; i <= 4000; i++) printf "--new --filter-mark=%d/0xFFFF --lua-desync=multisplit:pos=%d ", i, i }' )
cp -f /opt/zapret2/config /tmp/big.cfg
( . $LUCI/comfunc.sh; cfg_file_set_param /tmp/big.cfg NFQWS2_OPT "$big" str ) > /tmp/big.log 2>&1
check "config value over 128 KB is written (fast method groups)" "[ \${#big} -gt 131072 ] && ! grep -q 'too long' /tmp/big.log && grep -q 'filter-mark=4000/0xFFFF' /tmp/big.cfg && sh -n /tmp/big.cfg"
CURL_H3_BIN=/opt/zapret2-luci/curl-h3
H3W() { i=0; while $H3 status | grep -q '^BUSY=1' && [ $i -lt 60 ]; do sleep 1; i=$((i+1)); done; }
SC=/tmp/sc; rm -rf $SC; mkdir -p $SC/pkg $SC/bad
A=$( $H3 status | sed -n 's/^ARCH=//p' )
XZ=/opt/zapret2-luci/xzdec
check "the shipped xz unpacker that runs on this CPU is in place after the install" "[ -x $XZ ] && [ \"\$($XZ < /usr/share/zapret2-luci/xzdec/test.xz)\" = 'xz ok' ] && $H3 status | grep -q '^UNXZ=1'"
mkdir -p $SC/mock
printf '#!/bin/sh\n[ \"$1\" = -V ] && { echo \"curl 8.0\"; echo \"Features: IPv6\"; exit 0; }\nexit 1\n' > $SC/mock/curl
printf '#!/bin/sh\necho called > %s\nexit 0\n' "$SC/ensure.called" > $SC/mock/start-stop-daemon
chmod 755 $SC/mock/curl $SC/mock/start-stop-daemon
CURLH3_AUTO_INSTALL=1 PATH=$SC/mock:$PATH $H3 ensure > /tmp/h3ensure.log 2>&1
check "ensure starts the verified HTTP/3 curl setup automatically when system curl lacks HTTP/3" "grep -q 'setup started' /tmp/h3ensure.log && [ -f $SC/ensure.called ]"
XD=/tmp/xzd; rm -rf $XD; mkdir -p $XD
cp /usr/share/zapret2-luci/xzdec/* $XD/
printf 'not a program\n' > $XD/xzdec.bad
{ echo bad; cat /usr/share/zapret2-luci/xzdec/order; } > $XD/order
CURL_H3_XZDEC_DIR=$XD CURL_H3_XZDEC_BIN=$XD/out/xzdec $H3 unxz-setup > /tmp/xzs.log 2>&1
check "...one that does not run here is skipped, the next of the list taken" "grep -q 'xz unpacker for ' /tmp/xzs.log && ! grep -q 'for bad' /tmp/xzs.log && [ \"\$($XD/out/xzdec < $XD/test.xz)\" = 'xz ok' ]"
echo bad > $XD/order
CURL_H3_XZDEC_DIR=$XD CURL_H3_XZDEC_BIN=$XD/none/xzdec $H3 unxz-setup > /tmp/xzs2.log 2>&1; rc=$?
check "...none runs here: refused, says so, nothing left" "[ $rc != 0 ] && grep -q 'no shipped xz unpacker runs on this CPU' /tmp/xzs2.log && [ ! -e $XD/none/xzdec ]"
if [ -s /tmp/h3-xz.tar.xz ]; then
	NX=curl-linux-$A-musl-9.9.8.tar.xz
	cp /tmp/h3-xz.tar.xz $SC/$NX
	printf '{"tag_name":"9.9.8","assets":[{"name":"%s","digest":"sha256:%s","browser_download_url":"file://%s"}]}\n' $NX "$( sha256sum $SC/$NX | cut -d' ' -f1 )" $SC/$NX > $SC/xz.json
	CURL_H3_PKG_ADD=false CURL_H3_API=file://$SC/xz.json $H3 install >/dev/null 2>&1; H3W
	check "a real .tar.xz installed through the shipped unpacker: no feed, no xz" "$H3 status | grep -q '^INSTALLED=1' && $H3 status | grep -q '^VERSION=9.9.8' && $H3 status | grep -q '^HTTP3=1' && ! grep -q 'installing xzdec' /tmp/zapret2.d/curlh3.log"
	$H3 remove >/dev/null 2>&1
else
	bad "the fixture /tmp/h3-xz.tar.xz is missing (run-openwrt-tests.sh copies it)"
fi
export CURL_H3_XZDEC_DIR=/tmp/xzd-none CURL_H3_XZDEC_BIN=/tmp/xzd-none/xzdec
check "status: not installed, the asset arch of this CPU, no xz here" "$H3 status | grep -q '^INSTALLED=0' && [ \"$A\" = x86_64 ] && $H3 status | grep -q '^UNXZ=0'"
cat > $SC/pkg/curl <<'EOS'
#!/bin/sh
[ "$1" = -V ] && { echo "curl 9.9.9 (x86_64-pc-linux-musl) libcurl/9.9.9 OpenSSL/4.0.0 ngtcp2/1.0 nghttp3/1.0"; echo "Features: alt-svc HTTP2 HTTP3 IPv6"; exit 0; }
exit 7
EOS
chmod 755 $SC/pkg/curl
N=curl-linux-$A-musl-9.9.9.tar.xz
( cd $SC/pkg && sha256sum curl > SHA256SUMS && tar -cf - curl SHA256SUMS | gzip > $SC/$N )
cp $SC/pkg/SHA256SUMS $SC/bad/; printf '#!/bin/sh\necho evil\n' > $SC/bad/curl
( cd $SC/bad && tar -cf - curl SHA256SUMS | gzip > $SC/bad.tar.xz )
mkrel() { printf '{"tag_name":"9.9.9","assets":[{"name":"%s","digest":"sha256:%s","browser_download_url":"file://%s"}]}\n' "$N" "$2" "$3" > $SC/$1; }
mkrel good.json "$( sha256sum $SC/$N | cut -d' ' -f1 )" $SC/$N
mkrel wrongsum.json 0000000000000000000000000000000000000000000000000000000000000000 $SC/$N
mkrel tampered.json "$( sha256sum $SC/bad.tar.xz | cut -d' ' -f1 )" $SC/bad.tar.xz
CURL_H3_PKG_ADD=false CURL_H3_API=file://$SC/good.json $H3 install >/dev/null 2>&1; H3W
check "no xz unpacker and xzdec cannot be installed: refused, says why" "$H3 status | grep -q '^RC=2' && grep -q 'installing xzdec' /tmp/zapret2.d/curlh3.log && $H3 status | grep -q '^LAST=.*cannot install the xz unpacker' && [ ! -e $CURL_H3_BIN ]"
export CURL_H3_UNXZ="gunzip -c"
CURL_H3_API=file://$SC/wrongsum.json $H3 install >/dev/null 2>&1; H3W
check "archive not matching GitHub's SHA-256: refused" "$H3 status | grep -q '^LAST=.*SHA-256 mismatch' && [ ! -e $CURL_H3_BIN ]"
CURL_H3_API=file://$SC/tampered.json $H3 install >/dev/null 2>&1; H3W
check "binary not matching the SHA256SUMS inside: refused" "$H3 status | grep -q '^LAST=.*does not match the SHA256SUMS' && [ ! -e $CURL_H3_BIN ]"
unset CURL_H3_UNXZ
printf '#!/bin/sh\n[ "$1" = xzdec ] || exit 1\nprintf "#!/bin/sh\\nexec gunzip -c\\n" > /usr/bin/xzdec\nchmod 755 /usr/bin/xzdec\n' > /tmp/fakepkg.sh
chmod 755 /tmp/fakepkg.sh
CURL_H3_PKG_ADD=/tmp/fakepkg.sh CURL_H3_API=file://$SC/good.json $H3 install > /tmp/h3i.log 2>&1
check "install runs in the background" "grep -q 'download started' /tmp/h3i.log"
H3W
check "installed with the xz unpacker it needed: checked twice, runs, has HTTP/3" "$H3 status | grep -q '^INSTALLED=1' && $H3 status | grep -q '^VERSION=9.9.9' && $H3 status | grep -q '^HTTP3=1' && grep -q 'xz unpacker installed' /tmp/zapret2.d/curlh3.log && grep -q 'binary matches SHA256SUMS' /tmp/zapret2.d/curlh3.log && $H3 status | grep -q '^UNXZ=1' && [ -x $CURL_H3_BIN ]"
rm -f /usr/bin/xzdec
check "curl_h3: the downloaded one when the router's has no HTTP/3" "[ \"\$(sh -c '. $LUCI/comfunc.sh; curl_h3')\" = $CURL_H3_BIN ]"
cat > /tmp/bc-curl.sh <<'EOS'
#!/bin/sh
echo "CURL=$CURL"
echo "* SUMMARY"
EOS
chmod 755 /tmp/bc-curl.sh
BLOCKCHECK2=/tmp/bc-curl.sh $BC start at1.test quick quic 4 1 1 5 1 >/dev/null 2>&1
i=0; while $BC status | grep -q 'state: running' && [ $i -lt 30 ]; do sleep 1; i=$((i+1)); done
check "blockcheck2 gets it for the QUIC test (its CURL variable)" "grep -q '^CURL=$CURL_H3_BIN' /tmp/zapret2.d/blockcheck.log && grep -q 'curl of blockcheck2: $CURL_H3_BIN' /tmp/zapret2.d/blockcheck.log"
BLOCKCHECK2=/tmp/bc-curl.sh $BC start at1.test quick tls13 4 1 1 5 1 >/dev/null 2>&1
i=0; while $BC status | grep -q 'state: running' && [ $i -lt 30 ]; do sleep 1; i=$((i+1)); done
check "...not for TLS 1.3 when the router's curl has it" "grep -q '^CURL=\$' /tmp/zapret2.d/blockcheck.log || curl -V | head -n 1 | grep -q 'mbedTLS/2\.'"
$H3 remove > /tmp/h3r.log 2>&1
check "remove" "grep -q removed /tmp/h3r.log && [ ! -e $CURL_H3_BIN ] && $H3 status | grep -q '^INSTALLED=0'"
export CURL_H3_UNXZ="gunzip -c"
$H3 auto > /tmp/h3a1.log 2>&1; rca=$?
check "the package postinst starts HTTP/3 curl setup, no manual download command remains" "if command -v apk >/dev/null; then tar -xzOf /lib/apk/db/scripts.tar.gz 2>/dev/null | grep -q 'curl-h3.sh ensure'; else grep -q 'curl-h3.sh ensure' /usr/lib/opkg/info/luci-app-zapret2*.postinst-pkg; fi && ! grep -q 'Download curl with HTTP/3' /www/luci-static/resources/view/zapret2/atui.js"
$H3 remove >/dev/null 2>&1
CURL_H3_API=file://$SC/good.json $H3 install >/dev/null 2>&1; H3W
check "install by hand after a removal" "$H3 status | grep -q '^INSTALLED=1'"
$H3 remove >/dev/null 2>&1
unset CURL_H3_UNXZ
unset CURL_H3_XZDEC_DIR CURL_H3_XZDEC_BIN
CURL_H3_UNXZ="gunzip -c" CURL_H3_API=file://$SC/good.json $H3 install >/dev/null 2>&1; H3W
}

sec_28()
{
echo
echo "================ [t+$(( $(date +%s) - T0 ))s] 28. the plugin updates itself from its releases ================"
(
	SU_WORK=/tmp/refresh-test
	mkdir -p "$SU_WORK"
	sed -n '/^pm_install()$/,/^}/p' "$SU" > "$SU_WORK/install.sh"
	. "$SU_WORK/install.sh"
	say() { :; }
	pm() { echo "$test_pm"; }
	record_call() {
		echo "$*" >> "$SU_WORK/calls"
		[ "$1" != update ] || return "$feed_rc"
	}
	opkg() { record_call "$@"; }
	apk() { record_call "$@"; }
	for test_pm in opkg apk; do
		case "$test_pm" in
			opkg) install_cmd="install lite tools" ;;
			apk) install_cmd="add --allow-untrusted --no-network lite tools" ;;
		esac
		for feed_rc in 0 1; do
			: > "$SU_WORK/calls"
			pm_install "" lite tools || exit 1
			[ "$(cat "$SU_WORK/calls")" = "$(printf '%s\n' update "$install_cmd")" ] || exit 1
		done
		: > "$SU_WORK/calls"
		pm_install --force-downgrade lite tools || exit 1
		! grep -qx update "$SU_WORK/calls" || exit 1
	done
) && ok "refresh lists once before upgrade, tolerate unavailable feeds and skip refresh on downgrade" || bad "package list refresh"
(
	sed -n '/^check_health()$/,/^}/p' "$SU" > /tmp/health-test.sh
	. /tmp/health-test.sh
	baseline="route dnsmasq dns"
	say() { :; }
	sleep() { :; }
	check_link() { [ "$1" != dns ] && return 0; attempts=$((attempts+1)); [ "$attempts" -ge "$ready" ]; }
	attempts=0; ready=3
	check_health && [ "$attempts" = 3 ] || exit 1
	attempts=0; ready=6
	! check_health && [ "$attempts" = 4 ]
) && ok "post-update DNS recovery and persistent loss" || bad "post-update health checks"
SUC=$(su_inst); SUN=${SUC%-r*}-r$(( ${SUC##*-r} + 1 ))
check "selfupdate: manual by default after install" "! grep -q zapret2-luci-selfupdate /etc/crontabs/root && $SU status | grep -q '^auto|off|'"
rm -f /etc/zapret2-luci/selfupdate.*; rm -rf /tmp/zapret2.d/su
$SU cron
echo "    installed $SUC, the next release $SUN; cron: $(grep zapret2-luci-selfupdate /etc/crontabs/root)"
check "selfupdate status: the installed package and version, the nightly run disabled by default" "$SU status | grep -q '^inst|$SUC|luci-app-zapret2\$' && $SU status | grep -q '^auto|off|' && ! grep -q zapret2-luci-selfupdate /etc/crontabs/root && $SU status | grep -q '^job|idle'"
su_as cur check > /tmp/su1.log 2>&1; su_as ok check > /tmp/su2.log 2>&1; su_as down check > /tmp/su3.log 2>&1
check "selfupdate check: the same release = nothing newer, the next one is named, an unreachable list says so" "grep -qE '^check\|[0-9]+\|$SUC\|\$' /tmp/su1.log && grep -qE '^check\|[0-9]+\|$SUN\|\$' /tmp/su2.log && grep -qE '^check\|[0-9]+\|\|http404\$' /tmp/su3.log"
$SU off > /tmp/su4.log 2>&1; : > /tmp/zapret2.d/su/log; su_as ok auto; rc=$?
check "selfupdate off: no cron line, the nightly run does nothing" "grep -q '^auto|off|' /tmp/su4.log && ! grep -q zapret2-luci-selfupdate /etc/crontabs/root && [ $rc = 0 ] && [ ! -s /tmp/zapret2.d/su/log ] && [ \"\$(su_inst)\" = $SUC ]"
$SU on > /tmp/su5.log 2>&1; $SU cron
check "selfupdate on: the cron line is back, once" "grep -q '^auto|on|03:' /tmp/su5.log && [ \$(grep -c zapret2-luci-selfupdate /etc/crontabs/root) = 1 ]"
su_as bad run > /tmp/su6.log 2>&1; rc6=$?
su_as nofile run > /tmp/su7.log 2>&1; rc7=$?
at_fake; su_as ok run > /tmp/su8.log 2>&1; rc8=$?; at_unfake
su_as nosig run > /tmp/su6b.log 2>&1; rc6b=$?; su_as badsig run > /tmp/su6c.log 2>&1; rc6c=$?
SUPUB=/usr/libexec/zapret2-luci/release.pub; su_as ok run > /tmp/su6d.log 2>&1; rc6d=$?; unset SUPUB
rm -f /etc/zapret2-luci/selfupdate.test; ZAPRET2_SELF_API=http://127.0.0.1:8099/self/ok ZAPRET2_SELF_DL=http://127.0.0.1:8099/self/ok/dl $SU check > /tmp/su6e.log 2>&1
SUMODE=$(ls -ldn /tmp/zapret2.d/su | cut -c1-10)
rm -rf /tmp/zapret2.d/su; ln -s /etc /tmp/zapret2.d/su; $SU status > /dev/null 2>&1; SUL=$( [ -L /tmp/zapret2.d/su ] && echo link || ls -ldn /tmp/zapret2.d/su | cut -c1-10 )
echo "    wrong checksum rc $rc6, no file rc $rc7, selection running rc $rc8; no signature rc $rc6b, a changed list rc $rc6c, signed with another key rc $rc6d; the work directory $SUMODE, in place of a link: $SUL"
check "selfupdate: a release without a signature, one whose signed list was changed and one signed with another key than the plugin's are not installed" "[ $rc6b = 35 ] && [ $rc6c = 35 ] && [ $rc6d = 35 ] && grep -q 'not signed with the key of this plugin' /tmp/su6d.log && [ \"\$(su_inst)\" = $SUC ]"
printf '%s\n' 'SU_API=http://127.0.0.1:8099/self/cur' 'SU_DL=http://127.0.0.1:8099/self/cur/dl' 'SU_PUB=/usr/libexec/zapret2-luci/release.pub' 'SU_PUB2=/tmp/su-test.pub' > /etc/zapret2-luci/selfupdate.test
ST1=$( $SU status | grep -c '^test|on|http://127.0.0.1:8099/self/cur$' ); $SU run v$SUC > /tmp/su6f.log 2>&1; rc6f=$?; rm -f /etc/zapret2-luci/selfupdate.test; ST2=$( $SU status | grep -c '^test|' )
check "selfupdate: a release signed with the second key of the package is accepted; a test setup shows in the status" "[ $rc6f = 0 ] && grep -q 'is installed already' /tmp/su6f.log && [ $ST1 = 1 ] && [ $ST2 = 0 ]"
check "selfupdate: the address of the releases cannot be given through the environment; its files live in a directory only root can enter, a link in its place is replaced" "! grep -q '^check|[0-9]*|$SUN|' /tmp/su6e.log && [ '$SUMODE' = 'drwx------' ] && [ '$SUL' = 'drwx------' ] && [ ! -e /etc/log ]"
check "selfupdate: a file that does not match the checksum of the release is not installed, a release without the package file neither, nothing while a selection runs; nothing left in /tmp" "[ $rc6 = 34 ] && grep -q 'does not match the signed checksum' /tmp/su6.log && [ $rc7 = 31 ] && [ $rc8 = 11 ] && [ \"\$(su_inst)\" = $SUC ] && [ ! -e /tmp/zapret2.d/su/work ] && [ ! -e /tmp/zapret2.d/su/run ] && [ ! -e /tmp/zapret2.d/su/pid ]"
SUBRK=v$SUN; su_as ok auto; rc9=$?; SUBRK=
check "selfupdate: previous signed packages are cached before installation" "grep -q 'Verified local recovery packages for $SUC' /tmp/zapret2.d/su/log"
tail -n 5 /tmp/zapret2.d/su/log | cut -c1-170 | sed 's/^/    /'
SK=$(su_line skip); SI=$(su_inst); su_as ok auto; rc10=$?
check "selfupdate: a release that fails its check after the install is taken back - the previous version is installed again and that release is not installed by itself any more" "[ $rc9 = 21 ] && [ '$SI' = $SUC ] && [ '$SK' = 'skip|$SUN' ] && [ $rc10 = 0 ] && $SU status | grep -qE '^last\|0\|[0-9]+\|$SUC\|$SUN\|skip\$' && [ \"\$(su_inst)\" = $SUC ] && [ -x $LUCI/autotune.sh ]"
su_as ok run > /tmp/su11.log 2>&1; rc11=$?
tail -n 2 /tmp/su11.log | cut -c1-170 | sed 's/^/    /'
check "selfupdate by hand: the next release is installed (also one the nightly run leaves alone), the previous one is remembered, one cron line, nothing left in /tmp" "[ $rc11 = 0 ] && [ \"\$(su_inst)\" = $SUN ] && [ \"\$(su_line prev)\" = 'prev|$SUC' ] && [ -z \"\$(su_line skip)\" ] && [ \$(grep -c zapret2-luci-selfupdate /etc/crontabs/root) = 1 ] && [ ! -e /tmp/zapret2.d/su/work ] && [ ! -e /tmp/zapret2.d/su/run ] && [ -x $LUCI/autotune.sh ] && [ -f /www/luci-static/resources/view/zapret2/service.js ]"
su_as ok run > /tmp/su12.log 2>&1; rc12=$?
check "selfupdate: nothing to do when the latest release is installed" "[ $rc12 = 0 ] && grep -q 'the signature of the release is valid' /tmp/su11.log && grep -q 'is installed already' /tmp/su12.log && $SU status | grep -qE '^last\|0\|[0-9]+\|$SUN\|$SUN\|same\$'"
su_as ok run v$SUC > /tmp/su13.log 2>&1; rc13=$?; SI=$(su_inst); su_as ok auto; rc14=$?
check "selfupdate: the way back by hand to the previous release; the nightly run then leaves alone the release that was left" "[ $rc13 = 0 ] && [ '$SI' = $SUC ] && [ \"\$(su_line skip)\" = 'skip|$SUN' ] && [ -z \"\$(su_line prev)\" ] && [ $rc14 = 0 ] && [ \"\$(su_inst)\" = $SUC ]"
check "selfupdate: a bad release name is refused" "! $SU start 'v1;reboot' && ! $SU run latest2 && ! $SU run v1.0-r1x"
rm -f /etc/zapret2-luci/selfupdate.skip
su_as ok start > /tmp/su15.log 2>&1
i=0; while ! $SU status | grep -q '^last|' && [ $i -lt 120 ]; do sleep 1; i=$((i+1)); done
echo "    start said: $(cat /tmp/su15.log); after ${i}s: $(su_line last) $(su_line job)"; tail -n 3 /tmp/zapret2.d/su/log | cut -c1-170 | sed 's/^/    /'
check "selfupdate start: the update runs on its own from a copy in /tmp and leaves its result" "grep -q '^started' /tmp/su15.log && $SU status | grep -qE '^last\|0\|[0-9]+\|$SUC\|$SUN\|ok\$' && [ \"\$(su_inst)\" = $SUN ]"
i=0; while [ -e /tmp/zapret2.d/su/run ] && [ $i -lt 10 ]; do sleep 1; i=$((i+1)); done
su_as ok run v$SUC > /dev/null 2>&1
rm -f /etc/zapret2-luci/selfupdate.skip /etc/zapret2-luci/selfupdate.prev
printf '#!/bin/sh
. %s/comfunc.sh
bg_run /tmp/bgt.pid "touch /tmp/bgt.ok"
' $LUCI > /tmp/bgt.sh; chmod 755 /tmp/bgt.sh; rm -f /tmp/bgt.ok; /tmp/bgt.sh; sleep 1
check "a job started in the background from a shell script really starts (start-stop-daemon by pid file: without one it finds the calling /bin/sh and refuses); no script starts one without a pid file" "[ -f /tmp/bgt.ok ] && ! grep -l 'start-stop-daemon -S -b -x /bin/sh' $LUCI/*.sh"
ZM=$(ls -ldn /tmp/zapret2.d | awk '{ print $1 $3 }')
rm -f /tmp/zapret2.d/.moved; : > /tmp/zapret2-old.one; : > /tmp/zapret2_old.two; : > /tmp/zapret2-fastfail.stat
: > /tmp/zapret2-old.other; chown 65534 /tmp/zapret2-old.other; ln -s /etc/passwd /tmp/zapret2-old.link; ( . $LUCI/comfunc.sh; tmp_migrate )
ZX=$( ls -d /tmp/zapret2.d/old.other /tmp/zapret2.d/old.link 2>/dev/null | wc -l ); : > /tmp/zapret2-old.again; ( . $LUCI/comfunc.sh; tmp_migrate ); ZY=$( ls /tmp/zapret2.d/old.again 2>/dev/null | wc -l )
rm -f /tmp/zapret2-old.other /tmp/zapret2-old.link /tmp/zapret2-old.again
ZG=$( ls /tmp/zapret2.d/old.one /tmp/zapret2.d/old.two /tmp/zapret2-fastfail.stat 2>/dev/null | wc -l ); ZO=$( ls /tmp/zapret2-old.one /tmp/zapret2_old.two 2>/dev/null | wc -l )
rm -f /tmp/zapret2.d/old.one /tmp/zapret2.d/old.two
echo "    the directory of the scratch files: $ZM; moved from the old names $ZG, left behind $ZO"
check "the scratch files of the scripts live in a directory of root that others cannot write to; files under the old names are moved into it at an install, the ones nfqws2 itself writes stay" "[ '$ZM' = drwxr-xr-x0 ] && [ $ZG = 3 ] && [ $ZO = 0 ]"
mkdir -p /tmp/zapret2.d/selfupd /tmp/zapret2-selfupd; : > /tmp/zapret2.d/selfupd/big.apk; : > /tmp/zapret2.d/selfupdate.res; ( . $LUCI/comfunc.sh; tmp_migrate )
check "an install clears what the update of older builds left in the scratch directory" "[ ! -e /tmp/zapret2.d/selfupd ] && [ ! -e /tmp/zapret2-selfupd ] && [ ! -e /tmp/zapret2.d/selfupdate.res ]"
check "the move of old scratch files takes only plain files of root (no link, no file of another user) and happens once" "[ $ZX = 0 ] && [ $ZY = 0 ]"
ZE1=$( env -u Z2_ENV LITE_DIR=/tmp/zm-lite sh -c '. /usr/libexec/zapret2-luci/comfunc.sh; echo "[$LITE_DIR]"' )
ZE2=$( LITE_DIR=/tmp/zm-lite sh -c '. /usr/libexec/zapret2-luci/comfunc.sh; echo "[$LITE_DIR]"' )
ZE3=$( env -u Z2_ENV sh -c '. /usr/libexec/zapret2-luci/comfunc.sh; LITE_DIR=/tmp/zm-lite sh -c ". /usr/libexec/zapret2-luci/comfunc.sh; echo [\$LITE_DIR]"' )
ZE4=$( Z2_ENV=wrong LITE_DIR=/tmp/zm-lite OTHERVAR_X=keep sh -c '. /usr/libexec/zapret2-luci/comfunc.sh; echo "[$LITE_DIR][$OTHERVAR_X]"' )
echo "    a test variable from outside: '$ZE1'; with the key of the scripts: '$ZE2'; from a script to its child: '$ZE3'; with a wrong key: '$ZE4'; the key file: $(ls -ln /etc/zapret2-luci/.envtoken | cut -c1-10)"
check "test variables given to a script from outside are dropped; the scripts pass them to their own children; other variables are left alone; the key is readable by root only" "[ '$ZE1' = '[]' ] && [ '$ZE2' = '[/tmp/zm-lite]' ] && [ '$ZE3' = '[/tmp/zm-lite]' ] && [ '$ZE4' = '[][keep]' ] && [ \"\$(ls -ln /etc/zapret2-luci/.envtoken | cut -c1-10)\" = '-rw-------' ]"
printf 'on 9 10 4 10\n' > /tmp/ffl1; printf 'on 9 $(id) 4\n' > /tmp/ffl2; head -c 5000 /dev/zero | tr '\0' '1' > /tmp/ffl3; ln -sf /etc/passwd /tmp/ffl4
FL=$( sh -c ". $LUCI/comfunc.sh; eval \"\$(sed -n '/^ff_line()/,/^}/p' $LUCI/diag.sh)\"; for f in 1 2 3 4; do ff_line /tmp/ffl\$f > /dev/null && printf y || printf n; done" ); rm -f /tmp/ffl1 /tmp/ffl2 /tmp/ffl3 /tmp/ffl4
check "a verdict file written by nfqws2 is taken only as one short line of a word and numbers (not a link, not other text)" "[ '$FL' = ynnn ]"
check "selfupdate: the suite goes on with the build under test" "[ \"\$(su_inst)\" = $SUC ] && $SU status | grep -q '^job|idle'"
}

sec_12()
{
echo
echo "================ [t+$(( $(date +%s) - T0 ))s] 12. package removal ================"
fx_env
pm_del luci-app-zapret2 >/dev/null 2>&1; rc=$?
[ $rc = 0 ] && ok "Full package removed (rc=0)" || bad "package remove rc=$rc"
check "catalog data and module gone" "[ \$(find /usr/share/zapret2-luci -type f 2>/dev/null | wc -l) = 0 ] && [ ! -e /usr/share/luci/menu.d/luci-app-zapret2-tools.json ] && ! grep -q zapret2-luci-catalogs /etc/crontabs/root"
check "helper scripts gone"   "[ \$(find $LUCI -type f 2>/dev/null | wc -l) = 0 ]"
check "views gone"            "[ ! -f /www/luci-static/resources/view/zapret2/service.js ]"
check "uci config kept"       "[ -f /etc/config/zapret2 ]"
check "zapret2 itself kept"   "[ -x /opt/zapret2/nfq2/nfqws2 ]"
check "cron left clean"       "! grep -q zapret2-luci-autoupdate /etc/crontabs/root"
check "the downloaded curl with HTTP/3 removed with the package" "[ ! -e /opt/zapret2-luci ]"
check "the nightly update is out of cron with the package" "! grep -q zapret2-luci-selfupdate /etc/crontabs/root"
pm_add $LITE $TOOLS >/dev/null 2>&1
SUC=$(su_inst); SUN=${SUC%-r*}-r$(( ${SUC##*-r} + 1 ))
su_as ok run > /tmp/su20.log 2>&1; rc=$?
tail -n 2 /tmp/su20.log | cut -c1-200 | sed 's/^/    /'
check "selfupdate with Lite + the tools module: both packages go to the next release in one step" "[ $rc = 0 ] && $SU status | grep -q '^inst|$SUN|luci-app-zapret2-lite,luci-app-zapret2-tools\$' && [ -x $LUCI/autotune.sh ]"
pm_del luci-app-zapret2-tools luci-app-zapret2-lite >/dev/null 2>&1; rm -f /etc/zapret2-luci/selfupdate.*
check "Lite and the tools module removed again" "[ \$(find $LUCI -type f 2>/dev/null | wc -l) = 0 ]"
}

sec_26()
{
echo
echo "================ [t+$(( $(date +%s) - T0 ))s] 26. complete removal (uninstall.sh) ================"
fx_env
pm_add $FULL >/dev/null 2>&1
$LUCI/uninstall.sh plan > /tmp/un-plan.log 2>&1
sed 's/^/    /' /tmp/un-plan.log | cut -c1-120
check "plan: zapret2, the package, settings kept" "grep -q '^/opt/zapret2 ' /tmp/un-plan.log && grep -q '^package luci-app-zapret2\$' /tmp/un-plan.log && grep -q '^kept: /etc/config/zapret2' /tmp/un-plan.log && [ -x /opt/zapret2/nfq2/nfqws2 ]"
check "plan purge: settings listed for removal" "$LUCI/uninstall.sh plan purge | grep -q '^/etc/config/zapret2, /etc/zapret2-luci'"
check "bad mode refused" "! $LUCI/uninstall.sh run everything >/dev/null 2>&1 && [ -x /opt/zapret2/nfq2/nfqws2 ]"
uci add_list zapret2.config.DEV_EXCLUDE=192.168.1.50; uci commit zapret2; $LUCI/devices.sh apply >/dev/null 2>&1
echo 'keep.example.com' >> /opt/zapret2/ipset/zapret-hosts-user.txt
mkdir -p /tmp/zapret2.d/un; cp $LUCI/uninstall.sh $LUCI/comfunc.sh /tmp/zapret2.d/un/
/tmp/zapret2.d/un/uninstall.sh run keep > /tmp/un.log 2>&1; rc=$?
sed 's/^/    /' /tmp/un.log | cut -c1-120 | tail -n 8
check "keep: zapret2 and the application removed" "[ $rc = 0 ] && [ ! -e /opt/zapret2 ] && [ ! -e /etc/init.d/zapret2 ] && [ ! -e /opt/zapret2.prev.tar.gz ] && [ \$(find $LUCI -type f 2>/dev/null | wc -l) = 0 ] && [ ! -f /www/luci-static/resources/view/zapret2/service.js ]"
check "keep: the per-device table and the cron tasks are gone" "! nft list table inet zapret2_luci_dev >/dev/null 2>&1 && ! grep -q zapret2-luci /etc/crontabs/root"
check "keep: settings and host lists stay" "[ -f /etc/config/zapret2 ] && tar -xzOf /etc/zapret2-luci/ipset.saved.tar.gz ipset/zapret-hosts-user.txt | grep -q keep.example.com"
pm_add $FULL >/dev/null 2>&1
check "reinstall after a removal: zapret2 back from the bundle, old settings in use" "[ -x /opt/zapret2/nfq2/nfqws2 ] && [ -L /etc/init.d/zapret2 ] && uci -q get zapret2.config.DEV_EXCLUDE | grep -q 192.168.1.50"
BV26=$( ls /usr/share/zapret2-luci/bundle/zapret2-v*-openwrt-embedded.tar.gz 2>/dev/null | sed 's/.*zapret2-v//; s/-openwrt-embedded.*//' )
pm_del luci-app-zapret2 >/dev/null 2>&1; echo 1.0.0 > /opt/zapret2/.zapret2-version; rm -f /tmp/zapret2.d/bundle-install.log
pm_add $FULL >/dev/null 2>&1
grep -E 'RESULT|Current' /tmp/zapret2.d/bundle-install.log | sed 's/^/    /'
check "installing Full over an older zapret2 updates it to the bundled release" "[ \"\$(cat /opt/zapret2/.zapret2-version)\" = \"$BV26\" ] && grep -q '^RESULT: (+)' /tmp/zapret2.d/bundle-install.log && [ -x /opt/zapret2/nfq2/nfqws2 ]"
pm_del luci-app-zapret2 >/dev/null 2>&1; echo 9.9.9 > /opt/zapret2/.zapret2-version; rm -f /tmp/zapret2.d/bundle-install.log
pm_add $FULL >/dev/null 2>&1
check "a newer zapret2 is left as it is, the same version is not installed again" "[ \"\$(cat /opt/zapret2/.zapret2-version)\" = 9.9.9 ] && grep -q '^RESULT: (G)' /tmp/zapret2.d/bundle-install.log"
echo "$BV26" > /opt/zapret2/.zapret2-version
mkdir -p /tmp/zapret2.d/un; cp $LUCI/uninstall.sh $LUCI/comfunc.sh /tmp/zapret2.d/un/
/tmp/zapret2.d/un/uninstall.sh run purge > /tmp/un2.log 2>&1; rc=$?
check "purge: nothing of zapret2 or the application is left" "[ $rc = 0 ] && [ ! -e /opt/zapret2 ] && [ ! -e /etc/config/zapret2 ] && [ ! -e /etc/zapret2-luci ] && [ ! -e /opt/zapret2-luci ] && [ ! -e /etc/init.d/zapret2 ] && [ \$(find $LUCI /usr/share/zapret2-luci -type f 2>/dev/null | wc -l) = 0 ] && ! ls /etc/hotplug.d/iface/*zapret2* >/dev/null 2>&1"
rm -rf /tmp/zapret2.d/un
pm_add $FULL >/dev/null 2>&1; pm_del luci-app-zapret2 >/dev/null 2>&1
check "left for the dev tools: zapret2 without the package" "[ -x /opt/zapret2/nfq2/nfqws2 ] && [ ! -e $LUCI/autotune.sh ]"
}

sec_29()
{
echo
echo "================ [t+$(( $(date +%s) - T0 ))s] 29. Telegram through Cloudflare ================"
TGS=$LUCI/tg.sh
rm -f /etc/zapret2-luci/tg.*; $TGS clean >/dev/null 2>&1
printf '%s\n' 'TG_URL=http://127.0.0.1:8099/tg/domains.txt' 'TG_UPORT=8099' 'TG_FIXIP=127.0.0.1' > /etc/zapret2-luci/tg.test
check "telegram: off by default - no relay, no firewall table, the status says off" "$TGS status | grep -q '^state|off$' && $TGS status | grep -q '^relay|stopped$' && ! nft list table inet zapret2_luci_tg"
if ! ucode -l socket -e 'exit(0)' >/dev/null 2>&1; then
	$TGS on > /tmp/tg-on.log 2>&1; rc=$?
	check "telegram: without the ucode socket module it says so and sets nothing up" "[ $rc != 0 ] && grep -q 'no ucode socket module' /tmp/tg-on.log && $TGS status | grep -q '^sock|missing$' && ! nft list table inet zapret2_luci_tg"
	$TGS off >/dev/null 2>&1; rm -f /etc/zapret2-luci/tg.test
	return 0
fi
cat > /tmp/tgc.uc <<'TGCEOF'
import * as socket from 'socket';
let s = socket.create(socket.AF_INET, socket.SOCK_STREAM, 0);
if (!s.connect({ address: '127.0.0.1', port: +ARGV[0] })) { print('noconnect'); exit(0); }
if (ARGV[6] == 'upgrade') system('/usr/libexec/zapret2-luci/tg.sh upgraded >/tmp/tg-upgrade.log 2>&1');
let out = '';
if (ARGV[1] == 'tls') out = chr(22, 3, 1, 2, 0) + 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx';
else { for (let i = 0; i < length(ARGV[1]); i += 2) out += chr(hex(substr(ARGV[1], i, 2))); out += ARGV[2] ?? ''; }
for (let i = 0; i < +(ARGV[5] ?? 0); i++) out += chr(i & 255);
s.send(out);
let got = '', want = +(ARGV[3] ?? 0);
while (true) {
	let r = socket.poll(4000, [ s, socket.POLLIN ]);
	if (!r || !r[0] || !r[0][1]) break;
	let d = s.recv(4096);
	if (!d || !length(d)) break;
	got += d;
	if (want && length(got) >= want) break;
}
let pl = +(ARGV[4] ?? 4);
if (!length(got)) print('closed');
else if (substr(got, pl) == out) print(substr(got, 0, pl) + ' same');
else print('other ', length(got));
TGCEOF
$TGS on > /tmp/tg-on.log 2>&1; rc=$?
$TGS status > /tmp/tg-st.log 2>&1
sed 's/^/    /' /tmp/tg-on.log; grep -E '^(up|chk|list|relay|nft)' /tmp/tg-st.log | sed 's/^/    /'
check "telegram: on - the list is read and decoded, the domains are asked, only the ones through which Telegram answers are used" "[ $rc = 0 ] && grep -q '^list|3|' /tmp/tg-st.log && grep -q '^up|tgok.test|127.0.0.1$' /tmp/tg-st.log && grep -q '^up|tgenc.co.uk|' /tmp/tg-st.log && ! grep -q '^up|tgbad' /tmp/tg-st.log && grep -q '^chk|tgbad.test|fail|403$' /tmp/tg-st.log"
check "telegram: on - the relay runs, the firewall table catches the networks of Telegram on 80, 443 and 5222 with a counter and sends them to the port of the data center" "grep -q '^relay|running$' /tmp/tg-st.log && grep -q '^nft|ok|' /tmp/tg-st.log && nft list table inet zapret2_luci_tg | grep -q 'tcp dport { 80, 443, 5222 } counter' && nft list table inet zapret2_luci_tg | grep -q '149.154.167.91-149.154.167.92 : 18484'"
TG1=$(ucode /tmp/tgc.uc 18482 f61f54f9e92dff37c967aa9fb6de01178dcd9cc33c39b7e148b337494e86f1ec941ca9fb1e4a9035da1dbc9b10785b132ac50662f2c217e55abc9e2c49e70c7a HELLO 73 2>&1)
TG2=$(ucode /tmp/tgc.uc 18480 f61f54f9e92dff37c967aa9fb6de01178dcd9cc33c39b7e148b337494e86f1ec941ca9fb1e4a9035da1dbc9b10785b132ac50662f2c217e55abc9e2c49e70c7a HELLO 73 2>&1)
TG3=$(ucode /tmp/tgc.uc 18484 f4ddeac98a081df41c27f9690c3c4945159f4c722d508db8e4b9a51f0540e133da3316d3082c1a985a9f2854694bf1e79db8ab901c425f2c68bfb9a8e49c4afc HELLO 73 2>&1)
TG4=$(ucode /tmp/tgc.uc 18480 f4ddeac98a081df41c27f9690c3c4945159f4c722d508db8e4b9a51f0540e133da3316d3082c1a985a9f2854694bf1e79db8ab901c425f2c68bfb9a8e49c4afc HELLO 0 2>&1)
TG5=$(ucode /tmp/tgc.uc 18482 tls 2>&1)
TG7=$(ucode /tmp/tgc.uc 18484 f61f54f9e92dff37c967aa9fb6de01178dcd9cc33c39b7e148b337494e86f1ec941ca9fb1e4a9035da1dbc9b10785b132ac50662f2c217e55abc9e2c49e70c7a HELLO 73 2>&1)
TG6=$(ucode /tmp/tgc.uc 18483 f4ddeac98a081df41c27f9690c3c4945159f4c722d508db8e4b9a51f0540e133da3316d3082c1a985a9f2854694bf1e79db8ab901c425f2c68bfb9a8e49c4afc HELLO 73 2>&1)
sleep 6; $TGS status > /tmp/tg-st.log 2>&1
echo "    port of DC2: '$TG1'; port without a DC, DC2 in the first packet: '$TG2'; port of DC4, no DC in the packet: '$TG3'; no DC anywhere: '$TG4'; a TLS hello: '$TG5'; the port of DC3, no DC in the packet: '$TG6'; the port of DC4, DC2 in the packet: '$TG7'; $(grep '^stat' /tmp/tg-st.log); pongs $(curl -s -m 3 http://127.0.0.1:8099/tg/pongs)"
check "telegram: for real - the bytes of a Telegram connection go through the relay inside a WebSocket to the name of its data center and the answer comes back unchanged (split frames put together, a ping answered and not passed on)" "[ '$TG1' = 'dc2: same' ] && [ \"\$(curl -s -m 3 http://127.0.0.1:8099/tg/pongs)\" -ge 1 ]"
check "telegram: the data center is the one the app wrote into its first packet, whatever address it called; a packet that names none goes by the address" "[ '$TG2' = 'dc2: same' ] && [ '$TG7' = 'dc2: same' ] && [ '$TG3' = 'dc4: same' ] && [ '$TG6' = 'dc3: same' ]"
check "telegram: what is not the Telegram protocol (a TLS hello) or names no data center is refused, and the status counts it" "[ '$TG4' = closed ] && [ '$TG5' = closed ] && awk -F'|' ' \$1 ==\"stat\" { exit !(\$3 == 5 && \$5 == 2) }' /tmp/tg-st.log"
nft add element inet zapret2_luci_tg tgunk '{ 203.0.113.9 }'; $TGS tick >/dev/null 2>&1
TGPL=$($TGS status | grep -c '^pool|203.0.113.9|18700$'); TGM1=$(nft list map inet zapret2_luci_tg tgl | grep -c '203.0.113.9 : 18700'); nft add element inet zapret2_luci_tg tgunk '{ 149.154.167.250 }'; $TGS tick >/dev/null 2>&1; TGH=$($TGS status | grep -c '^pool|149.154.167.250|18720$')
TL3=$(ucode /tmp/tgc.uc 18700 f8442a15cfe4940a2319085407c28e82fab375b94f14465406dddc56cde754d346f79eebe5f2a7f936546c808a1a00353404d893d614171343c37dbd786d49ba362207c4ab5cfd680d781517531555e44e3d7ac58de6a9d0ab13a6aca5b10b2b5a '' 0 2>&1)
TL1=$(ucode /tmp/tgc.uc 18700 5ef4bb35e876e60c47fd18da1504bc1e268938e75728a7ad8f1d01794d5951fd7d3249a269c74d12670d5895958202d6f2d0557277b295a73fca896e8de7479bed1ed0a26c594836c001a905aa83ba6c7838d2baf6f123bcd7081861340ed61bd1 RIGHTDC=4 110 2>&1)
TL2=$(ucode /tmp/tgc.uc 18700 f8442a15cfe4940a2319085407c28e82fab375b94f14465406dddc56cde754d346f79eebe5f2a7f936546c808a1a00353404d893d614171343c37dbd786d49ba362207c4ab5cfd680d781517531555e44e3d7ac58de6a9d0ab13a6aca5b10b2b5a '' 101 2>&1)
TL4=$(ucode /tmp/tgc.uc 18701 5ef4bb35e876e60c47fd18da1504bc1e268938e75728a7ad8f1d01794d5951fd7d3249a269c74d12670d5895958202d6f2d0557277b295a73fca896e8de7479bed1ed0a26c594836c001a905aa83ba6c7838d2baf6f123bcd7081861340ed61bd1 RIGHTDC=9 0 2>&1)
TL5=$(ucode /tmp/tgc.uc 18720 f8442a15cfe4940a2319085407c28e82fab375b94f14465406dddc56cde754d346f79eebe5f2a7f936546c808a1a00353404d893d614171343c37dbd786d49ba362207c4ab5cfd680d781517531555e44e3d7ac58de6a9d0ab13a6aca5b10b2b5a '' 101 2>&1)
TL6=$(ucode /tmp/tgc.uc 18720 5ef4bb35e876e60c47fd18da1504bc1e268938e75728a7ad8f1d01794d5951fd7d3249a269c74d12670d5895958202d6f2d0557277b295a73fca896e8de7479bed1ed0a26c594836c001a905aa83ba6c7838d2baf6f123bcd7081861340ed61bd1 RIGHTDC=4 110 2>&1)
TL7=$(ucode /tmp/tgc.uc 18720 f8442a15cfe4940a2319085407c28e82fab375b94f14465406dddc56cde754d346f79eebe5f2a7f936546c808a1a00353404d893d614171343c37dbd786d49ba362207c4ab5cfd680d781517531555e44e3d7ac58de6a9d0ab13a6aca5b10b2b5a '' 101 2>&1)
sleep 6; $TGS tick >/dev/null 2>&1; $TGS status > /tmp/tg-st2.log 2>&1
echo "    an address not in the table: its own port $TGPL (map $TGM1); a new key before anything is known: '$TL3'; a key Telegram knows only in DC4: '$TL1'; a new key after that: '$TL2'; a key no data center knows: '$TL4'; $(grep -E '^(tr|learned)' /tmp/tg-st2.log | tr '\n' ' ')"
check "telegram: an address that is not in the table gets a port of its own at the minute step" "[ $TGPL = 1 ] && [ $TGM1 = 1 ]"
check "telegram: for such an address the relay asks the data centers in turn with the connection of an app that has a key - the one that does not answer 'no such key' is the right one, the app sees only its answer" "[ '$TL1' = 'dc4: same' ] && grep -qE '^tr\|[1-9][0-9]*\|2$' /tmp/tg-st2.log"
echo "    an address of a range whose data center is usual: port of that range $TGH; a new key before learning: '$TL5'; a key known only in DC4: '$TL6'; a new key after: '$TL7'"
check "telegram: an address of a range with a usual data center goes there until it is learned (an app that makes a new key is not left waiting), and the answers of Telegram correct it" "[ $TGH = 1 ] && [ '$TL5' = 'dc2: same' ] && [ '$TL6' = 'dc4: same' ] && [ '$TL7' = 'dc4: same' ]"
check "telegram: until the data center of an address is known a connection without a key is refused, afterwards it goes to the learned one; a key no data center knows ends closed" "[ '$TL3' = closed ] && [ '$TL2' = 'dc4: same' ] && [ '$TL4' = closed ]"
check "telegram: the learned address is kept in /etc and goes into the table with the port of its data center" "grep -q '^203.0.113.9 4 ' /etc/zapret2-luci/tg.learned && grep -q '^learned|203.0.113.9|4$' /tmp/tg-st2.log && nft list map inet zapret2_luci_tg tgl | grep -q '203.0.113.9 : 18484'"
TGP=$(cat /tmp/zapret2.d/tg.pid); $TGS tick >/dev/null 2>&1
check "telegram: the status counts how relayed connections ended (by the app, by the server with its close code, idle, error)" "grep -qE '^cl[|]pub-(client|server-[0-9a-z_-]+)[|][1-9]' /tmp/tg-st.log && grep -q '^big[|]' /tmp/tg-st.log"
check "telegram: the status says why connections were refused, how long the opening took" "grep -q '^why|0|1|0|0|0|1$' /tmp/tg-st.log && grep -qE '^hs\|5\|[0-9]+\|[0-9]+\|0$' /tmp/tg-st.log"
check "telegram: the minute step leaves a running relay alone" "[ \"\$(cat /tmp/zapret2.d/tg.pid)\" = '$TGP' ]"
kill $TGP; nft delete table inet zapret2_luci_tg; sleep 1; $TGS tick >/dev/null 2>&1
check "telegram: a relay that died and a table that was removed are put back by the minute step" "$TGS status | grep -q '^relay|running$' && nft list chain inet zapret2_luci_tg luci_tgnat && [ \"\$(cat /tmp/zapret2.d/tg.pid)\" != '$TGP' ]"
TGP2=$(cat /tmp/zapret2.d/tg.pid); sed -i 's/127.0.0.1$/127.0.0.2/' /tmp/zapret2.d/tg.up; $TGS tick >/dev/null 2>&1
check "telegram: another address of the same domains does not restart the relay" "[ \"\$(cat /tmp/zapret2.d/tg.pid)\" = '$TGP2' ]"
check "telegram: after a restart of the relay the learned address is in the table again" "nft list map inet zapret2_luci_tg tgl | grep -q '203.0.113.9 : 18484'"
$TGS domain 'x;id' > /tmp/tg-d0.log 2>&1; rc0=$?
$TGS domain tgbad.test > /tmp/tg-d1.log 2>&1
check "telegram: a domain of one's own replaces the list; a bad name is refused; when it does not answer nothing is caught (devices are not sent into a dead relay)" "[ $rc0 != 0 ] && grep -q 'no domain answers' /tmp/tg-d1.log && $TGS status | grep -q '^own|tgbad.test$' && ! nft list table inet zapret2_luci_tg && $TGS status | grep -q '^relay|stopped$'"
$TGS domain - > /tmp/tg-d2.log 2>&1
check "telegram: an empty domain returns to the list and the relay runs again" "grep -q '^on, 2 domain' /tmp/tg-d2.log && $TGS status | grep -q '^relay|running$' && nft list chain inet zapret2_luci_tg luci_tgnat"
$TGS workerkey wrongkey0123456789ab; $TGS worker tgwk.test > /tmp/tg-w0.log 2>&1; rcw0=$?
$TGS workerkey suitekey0123456789ab; $TGS worker 'https://tgwk.test/, tgwk2.test' > /tmp/tg-w1.log 2>&1; rcw1=$?
WK1=$($TGS serverkey tgwk.test); WK2=$($TGS serverkey tgwk2.test); WKC1=$($TGS workercode tgwk.test | sed -n 's/^const KEY = "\(.*\)";$/\1/p'); WKC2=$($TGS workercode tgwk2.test | sed -n 's/^const KEY = "\(.*\)";$/\1/p')
TW1=$(ucode /tmp/tgc.uc 18482 160301003c010000380303000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f00000213010100000d000000090007000004742e6d65 '' 78 13 2>&1)
TXWEB=$(ucode /tmp/tgc.uc 18488 160301003c010000380303000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f00000213010100000d000000090007000004742e6d65 '' 78 13 2>&1)
TW2=$(ucode /tmp/tgc.uc 18482 f61f54f9e92dff37c967aa9fb6de01178dcd9cc33c39b7e148b337494e86f1ec941ca9fb1e4a9035da1dbc9b10785b132ac50662f2c217e55abc9e2c49e70c7a HELLO 92 23 2>&1)
TW3=$(ucode /tmp/tgc.uc 18702 5ef4bb35e876e60c47fd18da1504bc1e268938e75728a7ad8f1d01794d5951fd7d3249a269c74d12670d5895958202d6f2d0557277b295a73fca896e8de7479bed1ed0a26c594836c001a905aa83ba6c7838d2baf6f123bcd7081861340ed61bd1 RIGHTDC=4 110 2>&1)
TX1=$(ucode /tmp/tgc.uc 18488 f61f54f9e92dff37c967aa9fb6de01178dcd9cc33c39b7e148b337494e86f1ec941ca9fb1e4a9035da1dbc9b10785b132ac50662f2c217e55abc9e2c49e70c7a HELLO 89 20 2>&1)
TXMEDIA=$(ucode /tmp/tgc.uc 18488 f61f54f9e92dff37c967aa9fb6de01178dcd9cc33c39b7e148b337494e86f1ec941ca9fb1e4a9035da1dbc9b10785b132ac50662f2c217e55abc9e2c49e70c7a HELLO 65625 20 65536 2>&1)
sleep 6; $TGS status > /tmp/tg-st3.log 2>&1
check "telegram: app traffic attributed to LAN peer, including downloads" "grep -qE '^device[|]127[.]0[.]0[.]1[|][0-9]+[|][1-9][0-9]*[|][0-9]+[|][0-9]+[|][0-9]+[|][1-9][0-9]*[|][1-9]' /tmp/tg-st3.log && grep -q '^race|' /tmp/tg-st3.log"
echo "    a Worker with another key: rc $rcw0; with the key of the router: rc $rcw1 ($(grep '^worker' /tmp/tg-st3.log)); a TLS hello for t.me: '$TW1'; an app connection: '$TW2'; a key known only in DC4 on an address that is not learned: '$TW3'; $(grep -E '^(raw|tr)' /tmp/tg-st3.log | tr '\n' ' ')"
check "telegram: one router key works on every saved Worker address; links are accepted, secrets stay out of status and key files are private" "[ $rcw0 != 0 ] && grep -q 'does not answer to the key' /tmp/tg-w0.log && [ $rcw1 = 0 ] && grep -q '^worker|tgwk.test|ok$' /tmp/tg-st3.log && grep -q '^worker|tgwk2.test|ok$' /tmp/tg-st3.log && [ '$WK1' = '$WK2' ] && [ '$WK1' = suitekey0123456789ab ] && [ '$WKC1' = '$WKC2' ] && [ \"\$(grep -c . /tmp/zapret2.d/tg.wk)\" = 2 ] && ! grep -q suitekey /tmp/tg-st3.log && [ \"\$(ls -ln /etc/zapret2-luci/tg.wkey | cut -c1-10)\" = '-rw-------' ] && [ \"\$(ls -ln /tmp/zapret2.d/tg.wk | cut -c1-10)\" = '-rw-------' ]"
echo "    with a Worker: $(grep '^mode' /tmp/tg-st3.log); a connection handed over with its address: '$TX1'"
check "telegram: exact relay follows Podkop mangle" "nft -y list chain inet zapret2_luci_tg luci_tgtp | grep -q 'hook prerouting priority -149;'"
check "telegram: with a Worker the connections are handed to the relay with the address they were sent to (tproxy, its routing rule), and go through the Worker to that very address and port" "grep -q '^mode|exact$' /tmp/tg-st3.log && nft list chain inet zapret2_luci_tg luci_tgtp | grep -q 'tproxy ip to 127.0.0.1:18488' && ip rule list | grep -q 'lookup 251' && ! nft list chain inet zapret2_luci_tg luci_tgnat | grep -q luci_tgdc && [ '$TX1' = 'raw:127.0.0.1:18488: same' ]"
check "telegram: with a Worker a TLS connection of a browser to an address of Telegram is carried to the site named in it, unchanged" "[ '$TW1' = 'raw:t.me:443: same' ] && [ '$TXWEB' = '$TW1' ] && grep -q '^raw|2|' /tmp/tg-st3.log"
check "telegram: with a Worker the apps go through it too, straight to the address of their data center, and not through the public domains" "[ '$TW2' = 'raw:149.154.167.51:443: same' ] && [ '$TXMEDIA' = '$TX1' ] && grep -q '^raw|2|[1-9]' /tmp/tg-st3.log"
TG_BEFORE=$(cat /tmp/zapret2.d/tg.pid)
nft add element inet zapret2_luci_tg wks4 '{ 192.0.2.77 }'
# r234 had no hook signature. Migration must preserve the live relay and DNS set.
rm -f /tmp/zapret2.d/tg.nft.sig
TXAFTER=$(ucode /tmp/tgc.uc 18488 f61f54f9e92dff37c967aa9fb6de01178dcd9cc33c39b7e148b337494e86f1ec941ca9fb1e4a9035da1dbc9b10785b132ac50662f2c217e55abc9e2c49e70c7a HELLO 8281 20 8192 upgrade 2>&1)
check "telegram: upgrade preserves open media socket, relay, DNS set and Worker route" "[ '$TXAFTER' = 'raw:127.0.0.1:18488: same' ] && [ \"\$(cat /tmp/zapret2.d/tg.pid)\" = '$TG_BEFORE' ] && nft list set inet zapret2_luci_tg wks4 | grep -q 192.0.2.77 && ip rule list | grep -q 'lookup 251'"
echo changed > /tmp/zapret2.d/tg.sha256
TXAFTER=$(ucode /tmp/tgc.uc 18488 f61f54f9e92dff37c967aa9fb6de01178dcd9cc33c39b7e148b337494e86f1ec941ca9fb1e4a9035da1dbc9b10785b132ac50662f2c217e55abc9e2c49e70c7a HELLO 8281 20 8192 upgrade 2>&1)
check "telegram: changed code waits for open media socket, relay, DNS set and Worker route" "[ '$TXAFTER' = 'raw:127.0.0.1:18488: same' ] && [ \"\$(cat /tmp/zapret2.d/tg.pid)\" = '$TG_BEFORE' ] && [ -f /tmp/zapret2.d/tg.upgrade ] && nft list set inet zapret2_luci_tg wks4 | grep -q 192.0.2.77 && ip rule list | grep -q 'lookup 251'"
(
	sed -n '/^tg_remaining()$/,/^}/p' "$TGS" > /tmp/grace.sh
	. /tmp/grace.sh
	TG_PENDING=/tmp/tg-grace-start
	TG_GRACE=600
	tg_now() { echo 1200; }
	echo 1100 > "$TG_PENDING"
	[ "$(tg_remaining)" = 500 ] || exit 1
	echo 599 > "$TG_PENDING"
	[ "$(tg_remaining)" -le 0 ]
) && ok "telegram: bounded restart even if busy" || bad "telegram upgrade deadline"
check "telegram: runtime reports build and bounded upgrade grace" "$TGS status | grep -qE '^runtime[|][0-9]+[|][1-6][0-9][0-9]$'"
$TGS tick >/dev/null 2>&1
check "telegram: once idle the new code starts without losing DNS entries or routing" "[ ! -e /tmp/zapret2.d/tg.upgrade ] && [ \"\$(cat /tmp/zapret2.d/tg.pid)\" != '$TG_BEFORE' ] && sha256sum -c /tmp/zapret2.d/tg.sha256 && nft list set inet zapret2_luci_tg wks4 | grep -q 192.0.2.77 && ip rule list | grep -q 'lookup 251'"
check "telegram: with a Worker the data center of an address is still found through the public domains (only there a wrong data center says 'no such key')" "[ '$TW3' = 'dc4: same' ] && grep -qE '^tr\|[1-9]' /tmp/tg-st3.log"
printf '%s\n' "TG_DNSVER='Dnsmasq version 2.90 Compile time options: IPv6 nftset'" 'TG_CONFDIR=/tmp/tgdns' 'TG_DNSCALLS=/tmp/tgdns.calls' >> /etc/zapret2-luci/tg.test; rm -rf /tmp/tgdns /tmp/tgdns.calls; mkdir -p /tmp/tgdns
$TGS sites 'bad;name' > /tmp/tg-s0.log 2>&1; rcs0=$?
$TGS sites 'https://www.Instagram.com/p/x, cdninstagram.com' > /tmp/tg-s1.log 2>&1; rcs1=$?; SD1=$(cat /tmp/tgdns/zapret2-luci-tgsites.conf 2>/dev/null); SC1=$(grep -c . /tmp/tgdns.calls 2>/dev/null)
$TGS tick >/dev/null 2>&1; SC2=$(grep -c . /tmp/tgdns.calls 2>/dev/null)
TS1=$(ucode /tmp/tgc.uc 18487 160301003c010000380303000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f00000213010100000d000000090007000004742e6d65 '' 78 13 2>&1); sleep 6; $TGS status > /tmp/tg-st5.log 2>&1
$TGS auto-add WWW.Example.ORG; $TGS auto-add example.org; $TGS auto-add instagram.com; SA1=$(cat /etc/zapret2-luci/tg.sites.auto 2>/dev/null | tr '\n' ' '); SD2=$(cat /tmp/tgdns/zapret2-luci-tgsites.conf 2>/dev/null)
$TGS status > /tmp/tg-st6.log 2>&1; $TGS auto-del example.org; SA2=$(ls /etc/zapret2-luci/tg.sites.auto 2>/dev/null | wc -l); SD3=$(cat /tmp/tgdns/zapret2-luci-tgsites.conf 2>/dev/null)
echo "    added by itself: '$SA1', drop-in '$SD2'; taken out: file $SA2, drop-in '$SD3'"
check "telegram sites: a site found blocked by address is added by itself once (not when listed by hand), joins the drop-in, is shown apart, and goes again when it opens directly" "[ '$SA1' = 'example.org ' ] && [ '$SD2' = 'nftset=/cdninstagram.com/contest.com/example.org/graph.org/instagram.com/quiz.directory/stel.com/t.me/telegra.ph/telegram.dog/telegram.me/telegram.org/telesco.pe/tg.dev/4#inet#zapret2_luci_tg#wks4' ] && grep -q '^autosite|example.org$' /tmp/tg-st6.log && [ $SA2 = 0 ] && [ '$SD3' = 'nftset=/cdninstagram.com/contest.com/graph.org/instagram.com/quiz.directory/stel.com/t.me/telegra.ph/telegram.dog/telegram.me/telegram.org/telesco.pe/tg.dev/4#inet#zapret2_luci_tg#wks4' ]"
$TGS sites - >/dev/null 2>&1; SD0=$(cat /tmp/tgdns/zapret2-luci-tgsites.conf 2>/dev/null); SC3=$(grep -c . /tmp/tgdns.calls 2>/dev/null)
echo "    a bad name: rc $rcs0; two sites: rc $rcs1, drop-in '$SD1', dnsmasq restarts $SC1 then $SC2 after a minute step; a TLS hello at the port of the sites: '$TS1'; $(grep -E '^(site|sites)' /tmp/tg-st5.log | tr '\n' ' '); built-in drop-in '$SD0', restarts $SC3"
check "telegram sites: names are taken as links or names (without www), a bad one is refused; dnsmasq gets one nftset line for them and is restarted once, not again while nothing changed" "[ $rcs0 != 0 ] && [ $rcs1 = 0 ] && [ '$SD1' = 'nftset=/cdninstagram.com/contest.com/graph.org/instagram.com/quiz.directory/stel.com/t.me/telegra.ph/telegram.dog/telegram.me/telegram.org/telesco.pe/tg.dev/4#inet#zapret2_luci_tg#wks4' ] && [ '$SC1' = 1 ] && [ '$SC2' = 1 ] && grep -q '^site|instagram.com$' /tmp/tg-st5.log && grep -q '^sites|on|' /tmp/tg-st5.log"
check "telegram sites: HTTPS to their addresses is redirected to the relay, QUIC to them refused, the fake addresses of Podkop left alone; a TLS connection there goes through the Worker to the name in its hello" "nft list chain inet zapret2_luci_tg luci_tgnat | grep -q 'ip daddr @wks4 ip daddr != 198.18.0.0/15 ip daddr != @tg4 tcp dport 443 counter packets [0-9]* bytes [0-9]* redirect to :18487' && nft list chain inet zapret2_luci_tg luci_tgq | grep -q 'udp dport 443 counter packets [0-9]* bytes [0-9]* reject' && [ '$TS1' = 'raw:t.me:443: same' ]"
check "telegram sites: an empty custom list keeps the built-in Telegram domains with one more restart of dnsmasq" "[ '$SD0' = 'nftset=/contest.com/graph.org/quiz.directory/stel.com/t.me/telegra.ph/telegram.dog/telegram.me/telegram.org/telesco.pe/tg.dev/4#inet#zapret2_luci_tg#wks4' ] && [ '$SC3' = 4 ]"
rm -rf /tmp/tgdns /tmp/tgdns.calls
$TGS worker dotonly.test > /tmp/tg-w2.log 2>&1; rcw2=$?; WKH=$(cut -d' ' -f1,4 /tmp/zapret2.d/tg.wk 2>/dev/null)
TX2=$(ucode /tmp/tgc.uc 18488 f61f54f9e92dff37c967aa9fb6de01178dcd9cc33c39b7e148b337494e86f1ec941ca9fb1e4a9035da1dbc9b10785b132ac50662f2c217e55abc9e2c49e70c7a HELLO 89 20 2>&1)
TCLOSE=$(ucode /tmp/tgc.uc 18488 f61f54f9e92dff37c967aa9fb6de01178dcd9cc33c39b7e148b337494e86f1ec941ca9fb1e4a9035da1dbc9b10785b132ac50662f2c217e55abc9e2c49e70c7a CLOSE 0 20 2>&1)
sleep 6; $TGS status > /tmp/tg-wends.log
check "telegram: Worker close reasons are counted separately by hostname" "grep -qE '^wkcl[|]tgwk.test[|]client[|][1-9]' /tmp/tg-st3.log && grep -q '^wkcl|dotonly.test|server-1011-read|1$' /tmp/tg-wends.log"
echo "    a Worker that answers only to its name with a dot at the end: rc $rcw2, asked as '$WKH'; a connection through it: '$TX2'"
check "telegram: a Worker whose plain host name gets no answer is asked by the name with a dot at the end, the check and the relay alike" "[ $rcw2 = 0 ] && [ '$WKH' = 'dotonly.test dotonly.test.' ] && [ '$TX2' = '$TX1' ] && [ -n '$TX1' ]"
printf '%s\n' 'TG_STALL_MS=900' >> /etc/zapret2-luci/tg.test
$TGS worker 'tgwk.test,tgwk2.test' > /tmp/tg-switch.log 2>&1
TSLOW=$(ucode /tmp/tgc.uc 18488 f61f54f9e92dff37c967aa9fb6de01178dcd9cc33c39b7e148b337494e86f1ec941ca9fb1e4a9035da1dbc9b10785b132ac50662f2c217e55abc9e2c49e70c7a STALL 89 20 2>&1)
TBACK=$(ucode /tmp/tgc.uc 18488 f61f54f9e92dff37c967aa9fb6de01178dcd9cc33c39b7e148b337494e86f1ec941ca9fb1e4a9035da1dbc9b10785b132ac50662f2c217e55abc9e2c49e70c7a STALL 89 20 2>&1)
sleep 6; $TGS status > /tmp/tg-switch-status.log
check "telegram: a silent Worker is cooled down and the next app connection goes through the backup" "[ '$TSLOW' = closed ] && [ '$TBACK' = '$TX1' ] && grep -q '^wkcl|tgwk.test|stall|1$' /tmp/tg-switch-status.log && grep -q '^wkcl|tgwk2.test|client|1$' /tmp/tg-switch-status.log"
check "telegram: log includes the stalled peer and Worker without authorization data" "$TGS errors > /tmp/tgevents && grep -qE '^tgevent[|][0-9]+[|]127[.]0[.]0[.]1[|][0-9]+[|]stall[|]0[|]tgwk[.]test[|]' /tmp/tgevents && ! grep -qiE 'Bearer|suitekey' /tmp/tgevents"
check "telegram: stall belongs to the local app peer" "grep -qE '^deverr[|]127[.]0[.]0[.]1[|]stall[|]1[|][0-9]+[|]0[|]0[|]tgwk[.]test$' /tmp/tg-switch-status.log"
check "telegram: quality and selection history without authorization headers" "grep -q '^quality|tgwk2.test|1|1|' /tmp/tg-switch-status.log && grep -q '^change|.*|tgwk2.test|app' /tmp/tg-switch-status.log && ! grep -qiE 'Bearer|suitekey' /tmp/tg-switch-status.log"
$TGS limit 10; $TGS tick >/dev/null 2>&1
check "telegram: RAM samples and monthly limit" "$TGS history | grep -Eq '^[0-9]+[|]' && $TGS status | grep -Eq '^month[|][0-9]+[|]10$' && ! $TGS limit abc"
printf '200001 999999 %s 1\n' "$(cat /tmp/zapret2.d/tg.pid)" > /tmp/zapret2.d/tg.month
echo "1|0|0|0|0" >> /tmp/zapret2.d/tg.history
$TGS tick >/dev/null 2>&1
expected=$(awk 'NR==1 {print $6+$7-1}' /tmp/zapret2.d/tg.stat)
check "telegram: month change counts only new bytes and drops expired samples" "[ \"$(awk '{print $2}' /tmp/zapret2.d/tg.month)\" = '$expected' ] && ! $TGS history | grep -q '^1|'"
check "telegram: reject unknown preference" "! $TGS prefer missing.test"
TGC=$($TGS workercode); $TGS worker - >/dev/null 2>&1
check "telegram: without a Worker the relay goes back to its ports: no tproxy chain, no routing rule" "$TGS status | grep -q '^mode|ports$' && ! nft list chain inet zapret2_luci_tg luci_tgtp >/dev/null 2>&1 && ! ip rule list | grep -q 'lookup 251' && nft list chain inet zapret2_luci_tg luci_tgnat | grep -q luci_tgdc"
check "telegram: the code of the Worker is given with the key of the router in it; without a Worker nothing of it is left running" "echo \"\$TGC\" | grep -q 'const KEY = \\\"suitekey0123456789ab\\\";' && ! echo \"\$TGC\" | grep -q __KEY__ && ! $TGS status | grep -q '^worker|' && [ ! -e /tmp/zapret2.d/tg.wk ]"
TG_OLD_PID=$(cat /tmp/zapret2.d/tg.pid)
echo changed > /tmp/zapret2.d/tg.sha256
: > /etc/zapret2-luci/tg.calls; ip rule add fwmark 0x10000000/0x10000000 lookup 251 priority 9951; ip route replace local default dev lo table 251; : > /tmp/zapret2.d/tg.turn
$TGS upgraded >/dev/null 2>&1
check "telegram: changed relay code gets a fresh process" "[ -s /tmp/zapret2.d/tg.pid ] && [ \"\$(cat /tmp/zapret2.d/tg.pid)\" != '$TG_OLD_PID' ] && sha256sum -c /tmp/zapret2.d/tg.sha256"
check "telegram: an upgrade removes what the call bridge of older builds left (its switch file, routing rule and table, credentials)" "[ ! -e /etc/zapret2-luci/tg.calls ] && [ ! -e /tmp/zapret2.d/tg.turn ] && ! ip rule list | grep -q 'lookup 251' && [ -z \"\$(ip route show table 251 2>/dev/null)\" ]"
$TGS off >/dev/null 2>&1
check "telegram: off - no relay process, no table, no pid file" "! nft list table inet zapret2_luci_tg && ! pgrep -f 'tgws.u[c]' && [ ! -e /tmp/zapret2.d/tg.pid ] && [ ! -e /etc/zapret2-luci/tg.on ]"
printf '%s\n' '1760000000 1 1 0 0 4294967297 1099511627777 0' > /tmp/zapret2.d/tg.stat
check "telegram: status preserves upload and download counters above 32 bits" "$TGS status | grep -q '^stat|1|1|0|0|4294967297|1099511627777|0|'"
rm -f /tmp/zapret2.d/tg.stat
rm -f /etc/zapret2-luci/tg.test /etc/zapret2-luci/tg.list /etc/zapret2-luci/tg.learned /etc/zapret2-luci/tg.wkey /etc/zapret2-luci/tg.worker /tmp/tgc.uc
}

sec_27()
{
echo
echo "================ [t+$(( $(date +%s) - T0 ))s] 27. Discord voice: socket module from the package, voice probe, Autotune ================"
fx_env; fx_at
UCS=$LUCI/ucsock.sh
VP=/usr/share/zapret2-luci/voiceprobe.uc
UD=/usr/share/zapret2-luci/ucode-socket
check "the socket module packages ship: 24.10 ipk and 25.12 apk of x86_64, every file with its sum" "[ -s $UD/25.12/x86_64.apk ] && [ -s $UD/24.10/x86_64.ipk ] && [ \$(grep -c . $UD/SHA256SUMS) = \$(ls $UD/24.10/*.ipk $UD/25.12/*.apk | wc -l) ] && [ \$(grep -c . $UD/SHA256SUMS) -gt 60 ]"
check "vtls: the discord_tls profile is the voice gateway one (not an own profile)" "$AT actions | grep -q '^vtls|--payload=tls_client_hello --lua-desync=multisplit\$' && [ -z \"\$($AT profiles)\" ]"
rm -f /tmp/zapret2.d/at.*.res
AUTOTUNE_VTLS_TARGETS=127.0.0.1:2053,127.0.0.1:8443 AUTOTUNE_VTLS_SNI=vc.discord.media AUTOTUNE_BC_LIST=/tmp/at-bclist.txt \
	$AT start vtls - - - quick 2 0 1 blockcheck - seq autotune > /tmp/vt-at.log 2>&1
i=0; while $AT status | grep -q 'state: running' && [ $i -lt 300 ]; do sleep 1; i=$((i+1)); done
grep -E '^vtls\|' /tmp/zapret2.d/autotune.res | cut -c1-120 | sed 's/^/    /'
check "vtls run: a split opens both ports every time, the drop none (the packets to 2053/8443 reach the test nfqws2)" "grep -q 'autotune started' /tmp/vt-at.log && grep -q 'voice gateway (TLS as vc.discord.media): 127.0.0.1:2053,127.0.0.1:8443' /tmp/zapret2.d/autotune.log && awk -F'|' '\$1 == \"vtls\" && \$5 == \"blockcheck\" && \$6 == \"--payload=tls_client_hello --lua-desync=multisplit:pos=2\" && \$2 > 0 && \$2 == \$3' /tmp/zapret2.d/autotune.res | grep -q . && grep -qE '^vtls\|0\|[0-9]+\|[0-9]*\|blockcheck\|--lua-desync=drop\$' /tmp/zapret2.d/autotune.res && ! nft list table inet zapret2_autotune >/dev/null 2>&1"
AUTOTUNE_VTLS_TARGETS=127.0.0.1:2053,127.0.0.9:2053 AUTOTUNE_VTLS_SNI=vc.discord.media AUTOTUNE_VTLS_CTL=at1.test AUTOTUNE_BC_LIST=/tmp/at-bclist.txt \
	$AT start vtls - - - quick 1 0 1 blockcheck - seq autotune > /tmp/vt-c1.log 2>&1
i=0; while $AT status | grep -q 'state: running' && [ $i -lt 300 ]; do sleep 1; i=$((i+1)); done
grep -E 'voice gateway|NOTE: vtls' /tmp/zapret2.d/autotune.log | cut -c1-150 | sed 's/^/    /'
check "vtls control: a server silent under a neutral name is left out with curl's code, the other one measured" "grep -q 'even under the name at1.test, left out: 127.0.0.9:2053 (rc=7 code=000' /tmp/zapret2.d/autotune.log && grep -q 'voice gateway answers under at1.test: 127.0.0.1:2053\$' /tmp/zapret2.d/autotune.log && grep -q '^vtls|.*|blockcheck|--payload=tls_client_hello --lua-desync=multisplit:pos=2\$' /tmp/zapret2.d/autotune.res"
AUTOTUNE_VTLS_TARGETS=127.0.0.9:2053,127.0.0.9:8443 AUTOTUNE_VTLS_CTL=at1.test AUTOTUNE_BC_LIST=/tmp/at-bclist.txt \
	$AT start vtls - - - quick 1 0 1 blockcheck - seq autotune > /tmp/vt-c2.log 2>&1
i=0; while $AT status | grep -q 'state: running' && [ $i -lt 60 ]; do sleep 1; i=$((i+1)); done
check "vtls control: nothing answers = the profile is skipped at once, the log says it is not the DPI" "grep -q 'NOTE: vtls: skipped - the voice gateway does not answer the probe even without the name the DPI looks for' /tmp/zapret2.d/autotune.log && ! grep -q '^vtls|' /tmp/zapret2.d/autotune.res && [ \$i -lt 30 ]"
uci set zapret2.config.NFQWS2_OPT='--filter-tcp=443 --filter-l7=tls --payload=tls_client_hello --lua-desync=multisplit:pos=1'
$AT render vtls '--payload=tls_client_hello --lua-desync=multisplit:pos=2' > /tmp/vt-r.txt 2>&1
check "no voice gateway profile: render puts one on the five ports, for discord.media, in front" "grep -v '^\$' /tmp/vt-r.txt | head -n 1 | grep -q '^--filter-tcp=2053,2083,2087,2096,8443 --hostlist-domains=discord.media --payload=tls_client_hello --lua-desync=multisplit:pos=2 --new\$'"
uci revert zapret2
i=0; while [ -f /tmp/zapret2.d/ucsock.pid ] && [ $i -lt 60 ]; do sleep 1; i=$((i+1)); done
if [ "$PM" != apk ]; then
	check "23.05: no module for this release; the voice check is refused and says why" "$UCS status | grep -q '^unavailable 23.05 ' && $AT start voice - - - quick 1 0 1 catalog-plugin - seq autotune | grep -q 'needs the ucode socket module: unavailable 23.05'"
	return 0
fi
sed 's/^/    /' /tmp/zapret2.d/ucsock.log 2>/dev/null
check "25.12: postinst installed the shipped socket module (apk --no-network)" "$UCS status | grep -qx ok && apk info -e ucode-mod-socket >/dev/null && grep -q '^ok: ' /tmp/zapret2.d/ucsock.log && grep -q '^ucode-mod-socket><' /etc/apk/world"
cp $UD/SHA256SUMS /tmp/ucs.sums
check "a package that does not match SHA256SUMS is refused" "mkdir -p /tmp/ucsd/25.12 && cp $UD/25.12/x86_64.apk /tmp/ucsd/25.12/ && echo 00 >> /tmp/ucsd/25.12/x86_64.apk && cp /tmp/ucs.sums /tmp/ucsd/SHA256SUMS && apk del ucode-mod-socket >/dev/null 2>&1 && UCSOCK_DIR=/tmp/ucsd $UCS install | grep -q '^refused: 25.12/x86_64.apk does not match' && ! $UCS status | grep -qx ok"
$UCS install > /tmp/ucs2.log 2>&1
check "installed again from the package" "grep -q '^ok: installed' /tmp/ucs2.log && $UCS status | grep -qx ok"
ucode $VP 127.0.0.40 50001 0 1000 1 > /tmp/vp1.txt 2>&1; rc=$?
check "voiceprobe: an open voice server answers the IP Discovery" "[ $rc = 0 ] && grep -qE '^ok [0-9]+ 50001\$' /tmp/vp1.txt"
ucode $VP 127.0.0.42 50001 0 500 1 > /tmp/vp2.txt 2>&1; rc=$?
check "voiceprobe: no answer = fail, rc 1" "[ $rc = 1 ] && grep -qx fail /tmp/vp2.txt"
ucode $VP 127.0.0.41 50001 0 500 1 > /tmp/vp3.txt 2>&1; rc=$?
check "voiceprobe: the DPI stand-in drops a flow that starts with the request" "[ $rc = 1 ]"
VOPT="$ATOPT --new
--name=discord_voice --filter-udp=19294-19344,50000-50100 --filter-l7=quic,discord,stun --payload=quic_initial,discord_ip_discovery,stun --lua-desync=fake:blob=0x00:repeats=6"
uci set zapret2.config.NFQWS2_OPT="$VOPT"; uci commit zapret2
$AT render voice '--payload=discord_ip_discovery,stun --lua-desync=fake:blob=0x00:repeats=11' > /tmp/v-r1.txt 2>&1
$AT render quic '--payload=quic_initial --lua-desync=fake:blob=fake_default_quic:repeats=11' > /tmp/v-r2.txt 2>&1
check "render voice replaces the voice profile, render quic the QUIC one (not the voice one)" "grep 'name=discord_voice' /tmp/v-r1.txt | grep -q 'repeats=11' && grep 'name=quic ' /tmp/v-r1.txt | grep -q 'repeats=6' && grep 'name=quic ' /tmp/v-r2.txt | grep -q 'repeats=11' && grep 'name=discord_voice' /tmp/v-r2.txt | grep -q 'blob=0x00:repeats=6' && [ \$(grep -c -- '--new' /tmp/v-r1.txt) = 4 ]"
check "the voice profile is not an own profile; actions lists it" "[ -z \"\$($AT profiles)\" ] && $AT actions | grep -q '^voice|--payload=quic_initial,discord_ip_discovery,stun --lua-desync=fake:blob=0x00:repeats=6\$'"
uci set zapret2.config.NFQWS2_OPT="$ATOPT"; uci commit zapret2
$AT render voice '--payload=discord_ip_discovery,stun --lua-desync=fake:blob=0x00:repeats=6' > /tmp/v-r3.txt 2>&1
check "no voice profile: render puts one in front of the others" "head -n 2 /tmp/v-r3.txt | grep -q '^--filter-udp=19294-19344,50000-50100 --filter-l7=discord,stun --payload=discord_ip_discovery,stun --lua-desync=fake:blob=0x00:repeats=6 --new\$' && grep -q 'name=google_tls' /tmp/v-r3.txt && [ \$(grep -c -- '--new' /tmp/v-r3.txt) = 4 ]"
rm -f /tmp/zapret2.d/at.*.res
AUTOTUNE_VOICE_TARGETS=127.0.0.41,127.0.0.40 AUTOTUNE_VOICE_DST=50001 AUTOTUNE_VOICE_WAIT=1000 $AT start voice - - - quick 2 0 1 catalog-plugin - seq autotune > /tmp/v-at.log 2>&1
i=0; while $AT status | grep -q 'state: running' && [ $i -lt 120 ]; do sleep 1; i=$((i+1)); done
grep -E '^voice\||^#open\|voice' /tmp/zapret2.d/autotune.res | cut -c1-130 | sed 's/^/    /'
check "voice run: the servers named in the log, the open one not counted" "grep -q 'autotune started' /tmp/v-at.log && grep -q 'voice servers: test 127.0.0.41, test 127.0.0.40' /tmp/zapret2.d/autotune.log && grep -q '^#open|voice|127.0.0.40' /tmp/zapret2.d/autotune.res"
check "voice run: no bypass fails on the blocked server, a fake in front of the request opens it every time, the fragments do not" "grep -q '^voice|0|2|[0-9]*|baseline|--payload=discord_ip_discovery,stun --lua-desync=pass\$' /tmp/zapret2.d/autotune.res && awk -F'|' '\$1 == \"voice\" && \$5 == \"catalog\" && \$6 == \"--payload=discord_ip_discovery,stun --lua-desync=fake:blob=0x000100002112a4426a6b6c6d6e6f707172737475:repeats=6\" && \$2 > 0 && \$2 == \$3' /tmp/zapret2.d/autotune.res | grep -q . && grep -qE '^voice\|0\|[0-9]+\|[0-9]*\|catalog\|.*ipfrag' /tmp/zapret2.d/autotune.res"
check "voice run: nothing left behind" "! nft list table inet zapret2_autotune >/dev/null 2>&1 && ! pgrep -f 'qnum=410' >/dev/null"
$AT apply voice '--payload=discord_ip_discovery,stun --lua-desync=fake:blob=0x000100002112a4426a6b6c6d6e6f707172737475:repeats=6' > /tmp/v-ap.log 2>&1; rc=$?
tail -n 2 /tmp/v-ap.log | sed 's/^/    /'
check "apply voice: the profile goes in front, the voice ports are intercepted (ports follow the profiles)" "[ $rc = 0 ] && uci -q get zapret2.config.NFQWS2_OPT | grep -v '^\$' | head -n 1 | grep -q 'filter-l7=discord,stun --payload=discord_ip_discovery,stun' && grep -q 'NFQWS2_PORTS_UDP=\"443,19294-19344,50000-50100\"' /opt/zapret2/config"
uci set zapret2.config.NFQWS2_OPT="$ATOPT"; uci commit zapret2; $LUCI/safe-apply.sh apply 0 sync >/dev/null 2>&1
}

ORDER="1 2 3 4 5 6 7 8 9 10 10b 11 13 14 15 16 17 18 19 20 21 22 23 29 25 27 24 28 12 26"
BASE="1 2 3 4 5"
for s in $ORDER; do
	if [ -n "$SUITE_ONLY" ]; then
		case " $BASE $SUITE_ONLY " in *" $s "*) ;; *) continue ;; esac
	fi
	z2env
	sec_$s
done
[ -n "$SUITE_ONLY" ] && echo "  (sections: $BASE + $SUITE_ONLY)"
echo
echo "=========================================================="
echo "  $PM chroot:  PASS=$PASS  FAIL=$FAIL"
echo "=========================================================="
[ $FAIL = 0 ]
