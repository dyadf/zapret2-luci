#!/bin/sh

EXE_DIR=$(cd "$(dirname "$0")" 2>/dev/null || exit 1; pwd)
[ -f "$EXE_DIR/comfunc.sh" ] || { echo "ERROR: file $EXE_DIR/comfunc.sh not found!"; exit 1; }
. $EXE_DIR/comfunc.sh

LOG=/tmp/zapret2.d/uninstall.log
PLUGINS="luci-app-zapret2-tools luci-app-zapret2 luci-app-zapret2-lite"

pm() { if command -v apk >/dev/null 2>&1; then echo apk; else echo opkg; fi; }

pkg_installed()
{
	if [ "$( pm )" = apk ]; then
		apk info -e "$1" >/dev/null 2>&1
	else
		opkg status "$1" 2>/dev/null | grep -q '^Status:.* installed'
	fi
}

pkg_remove()
{
	if [ "$( pm )" = apk ]; then
		apk del "$@"
	else
		opkg remove "$@"
	fi
}

plan()
{
	local p
	if pkg_installed zapret2; then
		echo "package zapret2 (with /opt/zapret2)"
	elif [ -d "$ZAPRET_BASE" ]; then
		echo "$ZAPRET_BASE (zapret2 installed as files), /etc/init.d/zapret2, its hotplug link"
	fi
	[ -f "$ZAPRET_BASE.prev.tar.gz" ] && echo "$ZAPRET_BASE.prev.tar.gz (backup of the previous zapret2)"
	[ -d /opt/zapret2-luci ] && echo "/opt/zapret2-luci (downloaded curl with HTTP/3)"
	for p in $PLUGINS; do pkg_installed $p && echo "package $p"; done
	if [ "$1" = purge ]; then
		echo "/etc/config/zapret2, /etc/zapret2-luci (settings, config history, catalogs)"
	else
		echo "kept: /etc/config/zapret2, /etc/zapret2-luci, the host lists (saved to /etc/zapret2-luci/ipset.saved.tar.gz)"
	fi
}

run()
{
	local mode=$1 p list=
	echo "### removing zapret2 and the LuCI application ($(date)), settings: $mode"
	[ -x /etc/init.d/zapret2 ] && { /etc/init.d/zapret2 stop; /etc/init.d/zapret2 disable; } >/dev/null 2>&1
	killall nfqws2 2>/dev/null
	[ -x "$LUCI_DIR/devices.sh" ] && "$LUCI_DIR/devices.sh" clear
	[ -x /usr/libexec/zapret2-luci/tg.sh ] && /usr/libexec/zapret2-luci/tg.sh clean >/dev/null 2>&1
	for p in zapret2_autotune zapret2_bc_shield zapret2_luci_gv zapret2_luci_tg; do nft delete table inet $p 2>/dev/null; done
	if [ "$mode" != purge ] && [ -d "$ZAPRET_BASE/ipset" ]; then
		mkdir -p /etc/zapret2-luci
		tar -czf /etc/zapret2-luci/ipset.saved.tar.gz -C "$ZAPRET_BASE" ipset 2>/dev/null && echo "host lists saved to /etc/zapret2-luci/ipset.saved.tar.gz"
	fi
	if pkg_installed zapret2; then
		echo "removing the package zapret2"
		pkg_remove zapret2 2>&1
	fi
	if [ -d "$ZAPRET_BASE" ]; then
		echo "removing $ZAPRET_BASE"
		[ -L /etc/init.d/zapret2 ] && rm -f /etc/init.d/zapret2
		rm -f /etc/rc.d/S??zapret2 /etc/rc.d/K??zapret2
		for p in /etc/hotplug.d/iface/??-zapret2; do [ -L "$p" ] && rm -f "$p"; done
		rm -rf "$ZAPRET_BASE"
	fi
	rm -f "$ZAPRET_BASE.prev.tar.gz"
	rm -rf /opt/zapret2-luci
	for p in $PLUGINS; do pkg_installed $p && list="$list $p"; done
	if [ "$mode" = purge ]; then
		[ -n "$list" ] && { echo "removing:$list"; pkg_remove $list 2>&1; }
		rm -f /etc/config/zapret2 /etc/config/zapret2-opkg /etc/config/zapret2.apk-new
		rm -rf /etc/zapret2-luci
		echo "settings removed"
	else
		[ -n "$list" ] && { echo "removing:$list"; pkg_remove $list 2>&1; }
	fi
	rm -f /tmp/luci-index* 2>/dev/null; rm -rf /tmp/luci-modulecache 2>/dev/null
	for f in /tmp/zapret2.d/* /tmp/zapret2.d/.moved; do
		case "$f" in */uninstall.log|*/un) ;; *) rm -rf "$f" ;; esac
	done
	echo "### done"
}

case "$1" in
	plan)
		plan "$2"
		;;
	run)
		case "$2" in keep|purge) ;; *) echo "usage: uninstall.sh run <keep|purge>"; exit 2 ;; esac
		run "$2"
		;;
	start)
		case "$2" in keep|purge) ;; *) echo "usage: uninstall.sh start <keep|purge>"; exit 2 ;; esac
		UN=/tmp/zapret2.d/un
		priv_dir $UN && cp -f "$0" $UN/uninstall.sh && cp -f "$EXE_DIR/comfunc.sh" $UN/comfunc.sh || { echo "ERROR: cannot copy the script to /tmp"; exit 1; }
		chmod 755 $UN/uninstall.sh
		bg_run $UN/pid "$UN/uninstall.sh run $2 > $LOG 2>&1; rm -rf $UN" || { echo "ERROR: cannot start"; exit 1; }
		echo "started"
		;;
	*)
		echo "usage: uninstall.sh start|run <keep|purge> | plan [purge]"
		exit 2
		;;
esac
exit 0
