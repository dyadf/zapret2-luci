#!/bin/sh

EXE_DIR=$(cd "$(dirname "$0")" 2>/dev/null || exit 1; pwd)

[ -f "$EXE_DIR/comfunc.sh" ] || { echo "ERROR: file $EXE_DIR/comfunc.sh not found!"; exit 1; }
. $EXE_DIR/comfunc.sh

LOG_FILE=/tmp/${ZAPRET_CFG_NAME}.d/autoupdate.log
LOCK_FILE=/tmp/${ZAPRET_CFG_NAME}.d/autoupdate.lock

au_status()
{
	local on=off at=
	[ "$( uci -q get $ZAPRET_CFG_SEC.AUTOUPDATE_ENABLE )" = 1 ] && on=on
	at=$( grep "$AUTOUPD_MARKER" $CRONTAB_FILE 2>/dev/null | awk '$1 ~ /^[0-9]+$/ && $2 ~ /^[0-9]+$/ && $3 == "*" && $4 == "*" && $5 == "*" { printf "%02d:%02d", $2, $1 }' )
	echo "auto|$on|$at"
}

case "$1" in
	status)
		au_status
		exit 0
		;;
	on|off)
		uci set $ZAPRET_CFG_SEC.AUTOUPDATE_ENABLE=$( [ "$1" = on ] && echo 1 || echo 0 )
		uci commit $ZAPRET_CFG_NAME
		apply_cron_task_autoupdate
		au_status
		exit 0
		;;
esac

opt_dry=
[ "$1" = "-n" ] && opt_dry=true

log()
{
	echo "$( date '+%Y-%m-%d %H:%M:%S' ) $*" >> $LOG_FILE
}

enabled="$( uci -q get $ZAPRET_CFG_SEC.AUTOUPDATE_ENABLE )"
if [ "$enabled" != "1" ] && [ "$opt_dry" != "true" ]; then
	cron_task "$AUTOUPD_MARKER" 0 "" "" "$AUTOUPD_SCRIPT"
	exit 0
fi

if [ -f "$LOCK_FILE" ]; then
	if kill -0 "$( cat $LOCK_FILE 2>/dev/null )" 2>/dev/null; then
		log "another auto update run is still active, skipped"
		exit 0
	fi
fi
echo $$ > $LOCK_FILE
trap 'rm -f $LOCK_FILE' EXIT INT TERM

if [ -f "$LOG_FILE" ]; then
	if [ "$( wc -c < "$LOG_FILE" )" -gt 65536 ]; then
		tail -n 200 "$LOG_FILE" > "$LOG_FILE.tmp" && mv -f "$LOG_FILE.tmp" "$LOG_FILE"
	fi
fi

pre_opt=
[ "$( uci -q get $ZAPRET_CFG_SEC.AUTOUPDATE_PRERELEASE )" = "1" ] && pre_opt="-p"

log "===== auto update started ====="

check_out="$( $LUCI_DIR/update-pkg.sh -c $pre_opt 2>&1 )"
check_rc=$?

if [ "$opt_dry" = "true" ]; then
	echo "$check_out" >> $LOG_FILE
	log "check finished, rc = $check_rc"
	exit $check_rc
fi

echo "$check_out" >> $LOG_FILE

if [ $check_rc -ne 0 ]; then
	log "update check failed, rc = $check_rc"
	zap_log "auto update: check failed (rc = $check_rc)"
	exit $check_rc
fi

if ! echo "$check_out" | grep -q '^RESULT: (L)'; then
	log "no newer release available, nothing to do"
	exit 0
fi

pkg_url="$( echo "$check_out" | grep -m1 '^ZAP_PKG_URL = ' | sed 's/^ZAP_PKG_URL = //' )"
if [ -z "$pkg_url" ]; then
	log "ERROR: release url not found in the check output"
	exit 1
fi

log "installing $pkg_url"
zap_log "auto update: installing $pkg_url"

inst_out="$( $LUCI_DIR/update-pkg.sh -u "$pkg_url" -f $pre_opt 2>&1 )"
inst_rc=$?
echo "$inst_out" >> $LOG_FILE

if echo "$inst_out" | grep -q '^RESULT: (+)'; then
	log "update installed successfully"
	zap_log "auto update: packages installed successfully"
	exit 0
fi

log "update failed, rc = $inst_rc"
zap_log "auto update: installation failed (rc = $inst_rc)"
exit $inst_rc
