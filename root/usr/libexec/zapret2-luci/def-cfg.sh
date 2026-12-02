#!/bin/sh

get_managed_param_list()
{
	cat <<-EOL
		FWTYPE
		POSTNAT
		FLOWOFFLOAD
		INIT_APPLY_FW
		DISABLE_IPV4
		DISABLE_IPV6
		FILTER_TTL_EXPIRED_ICMP
		MODE_FILTER
		DISABLE_CUSTOM
		WS_USER
		DAEMON_LOG_ENABLE
		DAEMON_LOG_SIZE_MAX
		DAEMON_LOG_FILE
		AUTOHOSTLIST_INCOMING_MAXSEQ
		AUTOHOSTLIST_RETRANS_MAXSEQ
		AUTOHOSTLIST_RETRANS_RESET
		AUTOHOSTLIST_RETRANS_THRESHOLD
		AUTOHOSTLIST_FAIL_THRESHOLD
		AUTOHOSTLIST_FAIL_TIME
		AUTOHOSTLIST_UDP_IN
		AUTOHOSTLIST_UDP_OUT
		AUTOHOSTLIST_DEBUGLOG
		DESYNC_MARK
		DESYNC_MARK_POSTNAT
		FILTER_MARK
		NFQWS2_ENABLE
		NFQWS2_PORTS_TCP
		NFQWS2_PORTS_UDP
		NFQWS2_TCP_PKT_OUT
		NFQWS2_TCP_PKT_IN
		NFQWS2_UDP_PKT_OUT
		NFQWS2_UDP_PKT_IN
		NFQWS2_PORTS_TCP_KEEPALIVE
		NFQWS2_PORTS_UDP_KEEPALIVE
		NFQWS2_OPT
	EOL
}

set_cfg_reset_values()
{
	local cfgname=${1:-$ZAPRET_CFG_NAME}
	local TAB="$( printf '\t' )"
	uci batch <<-EOF
		set $cfgname.config.run_on_boot='0'
		# settings for the zapret2 service
		set $cfgname.config.FWTYPE='nftables'
		set $cfgname.config.POSTNAT='1'
		set $cfgname.config.FLOWOFFLOAD='donttouch'
		set $cfgname.config.INIT_APPLY_FW='1'
		set $cfgname.config.DISABLE_IPV4='0'
		set $cfgname.config.DISABLE_IPV6='1'
		set $cfgname.config.FILTER_TTL_EXPIRED_ICMP='1'
		set $cfgname.config.MODE_FILTER='hostlist'
		set $cfgname.config.DISABLE_CUSTOM='1'
		set $cfgname.config.WS_USER='daemon'
		set $cfgname.config.DAEMON_LOG_ENABLE='0'
		set $cfgname.config.DAEMON_LOG_SIZE_MAX='2000'
		set $cfgname.config.DAEMON_LOG_FILE='/tmp/zapret2+<DAEMON_NAME>+<DAEMON_IDNUM>+<DAEMON_CFGNAME>.log'
		# autohostlist options
		set $cfgname.config.AUTOHOSTLIST_INCOMING_MAXSEQ='4096'
		set $cfgname.config.AUTOHOSTLIST_RETRANS_MAXSEQ='32768'
		set $cfgname.config.AUTOHOSTLIST_RETRANS_RESET='1'
		set $cfgname.config.AUTOHOSTLIST_RETRANS_THRESHOLD='3'
		set $cfgname.config.AUTOHOSTLIST_FAIL_THRESHOLD='3'
		set $cfgname.config.AUTOHOSTLIST_FAIL_TIME='60'
		set $cfgname.config.AUTOHOSTLIST_UDP_IN='1'
		set $cfgname.config.AUTOHOSTLIST_UDP_OUT='4'
		set $cfgname.config.AUTOHOSTLIST_DEBUGLOG='0'
		# nfqws2 options
		set $cfgname.config.NFQWS2_ENABLE='1'
		set $cfgname.config.DESYNC_MARK='0x40000000'
		set $cfgname.config.DESYNC_MARK_POSTNAT='0x20000000'
		set $cfgname.config.FILTER_MARK='$TAB'
		set $cfgname.config.NFQWS2_PORTS_TCP='80,443'
		set $cfgname.config.NFQWS2_PORTS_UDP='443'
		set $cfgname.config.NFQWS2_TCP_PKT_OUT='20'
		set $cfgname.config.NFQWS2_TCP_PKT_IN='10'
		set $cfgname.config.NFQWS2_UDP_PKT_OUT='5'
		set $cfgname.config.NFQWS2_UDP_PKT_IN='3'
		set $cfgname.config.NFQWS2_PORTS_TCP_KEEPALIVE='0'
		set $cfgname.config.NFQWS2_PORTS_UDP_KEEPALIVE='0'
		# auto update options (used by this LuCI application only)
		set $cfgname.config.AUTOUPDATE_ENABLE='0'
		set $cfgname.config.AUTOUPDATE_SCHEDULE='0 5 * * *'
		set $cfgname.config.AUTOUPDATE_CRONTAB='$TAB'
		set $cfgname.config.AUTOUPDATE_PRERELEASE='0'
		# external host lists (hostlist-ext.sh, used by this LuCI application only)
		set $cfgname.config.HOSTLIST_EXT_ENABLE='0'
		set $cfgname.config.HOSTLIST_EXT_SCHEDULE='0 4 * * *'
		# strategy catalogs (catalog.sh); CATALOG_SRC unset = the default sources
		set $cfgname.config.CATALOG_ENABLE='0'
		set $cfgname.config.CATALOG_SCHEDULE='30 4 * * 1'
		# NFQWS2_PORTS_TCP/UDP follow the --filter-tcp/udp ports of NFQWS2_OPT
		set $cfgname.config.NFQWS2_PORTS_SYNC='1'
		# seconds to wait for a confirmation before an apply is rolled back
		set $cfgname.config.SAFE_APPLY_TIMEOUT='60'
		# save changes
		commit $cfgname
	EOF
	return 0
}

clear_nfqws_strat()
{
	local cfgname=${1:-$ZAPRET_CFG_NAME}
	local TAB="$( printf '\t' )"
	uci batch <<-EOF
		set $cfgname.config.MODE_FILTER='hostlist'
		set $cfgname.config.NFQWS2_PORTS_TCP='80,443'
		set $cfgname.config.NFQWS2_PORTS_UDP='443'
		set $cfgname.config.NFQWS2_OPT='$TAB'
		commit $cfgname
	EOF
}

nfqws2_opt_preset()
{
	local strat="$1"
	cat <<-EOT

		--comment=Strategy__$strat
		--filter-tcp=80 --filter-l7=http <HOSTLIST> --payload=http_req --lua-desync=fake:blob=fake_default_http:tcp_md5 --lua-desync=multisplit:pos=method+2 --new
		--filter-tcp=443 --filter-l7=tls <HOSTLIST> --payload=tls_client_hello --lua-desync=fake:blob=fake_default_tls:tcp_md5:tcp_seq=-10000 --lua-desync=multidisorder:pos=1,midsld --new
		--filter-udp=443 --filter-l7=quic <HOSTLIST_NOAUTO> --payload=quic_initial --lua-desync=fake:blob=fake_default_quic:repeats=6
	EOT
}

apply_nfqws_preset()
{
	local strat="$1"
	local cfgname="$2"
	local mode="$3"
	local opt
	opt="$( nfqws2_opt_preset "$strat" )"
	uci -q set "$cfgname.config.MODE_FILTER=$mode"
	uci -q set "$cfgname.config.NFQWS2_PORTS_TCP=80,443"
	uci -q set "$cfgname.config.NFQWS2_PORTS_UDP=443"
	uci -q set "$cfgname.config.NFQWS2_OPT=$opt"
	uci commit $cfgname
}

nfqws2_opt_tuned()
{
	local B="$ZAPRET_BASE"
	cat <<-EOT

		--comment=Strategy__tuned
		--blob=fake_quic:@$B/files/fake/quic_initial_www_google_com.bin --blob=stun_fake:@$B/files/fake/stun.bin
		--name=google_tls --filter-tcp=443 --filter-l7=tls --hostlist=$B/ipset/zapret-hosts-google.txt --hostlist-exclude=$B/ipset/zapret-hosts-user-exclude.txt --payload=tls_client_hello --lua-desync=multidisorder_legacy:pos=6,host+3,midsld+2 --new
		--filter-tcp=443 --filter-l7=tls --hostlist-exclude=$B/ipset/zapret-hosts-user-exclude.txt --payload=tls_client_hello --lua-desync=hostfakesplit:host=google.com:midhost=midsld:tcp_ack=-66000:tcp_ts_up:tls_mod=rnd,dupsid:badsum --new
		--name=quic --filter-udp=443 --filter-l7=quic --hostlist-exclude=$B/ipset/zapret-hosts-user-exclude.txt --payload=quic_initial --lua-desync=fake:blob=fake_default_quic:repeats=11 --new
		--name=discord_tls --filter-tcp=2053,2083,2087,2096,8443 --hostlist-domains=discord.media --payload=tls_client_hello --lua-desync=fake:blob=fake_default_tls:tls_mod=rnd,dupsid,sni=www.google.com:tcp_seq=-10000:repeats=11 --lua-desync=multidisorder:pos=1,midsld --new
		--name=discord_voice --filter-udp=19294-19344,50000-50100 --filter-l7=quic,discord,stun --payload=quic_initial,discord_ip_discovery,stun --lua-desync=fake:blob=stun_fake:repeats=6
	EOT
}

apply_tuned_preset()
{
	local cfgname="$1"
	local opt
	opt="$( nfqws2_opt_tuned )"
	uci -q set "$cfgname.config.MODE_FILTER=hostlist"
	uci -q set "$cfgname.config.NFQWS2_PORTS_TCP=443,2053,2083,2087,2096,8443"
	uci -q set "$cfgname.config.NFQWS2_PORTS_UDP=443,19294-19344,50000-50100"
	uci -q set "$cfgname.config.NFQWS2_TCP_PKT_OUT=20"
	uci -q set "$cfgname.config.NFQWS2_TCP_PKT_IN=3"
	uci -q set "$cfgname.config.NFQWS2_UDP_PKT_OUT=5"
	uci -q set "$cfgname.config.NFQWS2_UDP_PKT_IN=3"
	uci -q set "$cfgname.config.NFQWS2_OPT=$opt"
	uci commit $cfgname
}

set_cfg_nfqws_strat()
{
	local strat=${1:--}
	local cfgname=${2:-$ZAPRET_CFG_NAME}

	if [ "$strat" = "empty" ]; then
		clear_nfqws_strat $cfgname
	fi
	if [ "$strat" = "default" ]; then
		apply_nfqws_preset "$strat" "$cfgname" hostlist
	fi
	if [ "$strat" = "autohostlist" ]; then
		apply_nfqws_preset "$strat" "$cfgname" autohostlist
	fi
	if [ "$strat" = "tuned" ]; then
		apply_tuned_preset "$cfgname"
	fi
	return 0
}

set_cfg_default_values()
{
	local opt_flags=${1:--}
	local opt_strat=$2
	local cfgname=${3:-$ZAPRET_CFG_NAME}

	if ! echo "$opt_flags" | grep -q "(skip_base)"; then
		set_cfg_reset_values $cfgname
	fi

	if [ -n "$opt_strat" ] && [ "$opt_strat" != "-" ]; then
		set_cfg_nfqws_strat "$opt_strat" $cfgname
	fi

	if echo "$opt_flags" | grep -q "(set_mode_autohostlist)"; then
		uci -q set $cfgname.config.MODE_FILTER='autohostlist'
	fi

	if echo "$opt_flags" | grep -q "(enable_custom_d)"; then
		uci -q set $cfgname.config.DISABLE_CUSTOM='0'
	fi

	uci commit $cfgname
	return 0
}
