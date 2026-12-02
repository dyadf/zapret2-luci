#!/bin/sh

EXE_DIR=$(cd "$(dirname "$0")" 2>/dev/null || exit 1; pwd)
[ -f "$EXE_DIR/comfunc.sh" ] || { echo "ERROR: file $EXE_DIR/comfunc.sh not found!"; exit 1; }
. $EXE_DIR/comfunc.sh

SD=/tmp/zapret2.d/safeapply
PREV="$SD/config.prev"
CAND="$SD/config.cand"
DEADLINE="$SD/deadline"
WD_PID="$SD/watchdog.pid"
LAST="$SD/last"
HIST="${SAFEAPPLY_HISTORY:-/etc/zapret2-luci/history}"
HIST_KEEP=5
SAVED="${SAFEAPPLY_SAVED:-/etc/zapret2-luci/saved}"
SAVED_MAX=5

now() { date +%s; }

nfq_up() { ${SAFEAPPLY_NFQ_CHECK:-pidof nfqws2} >/dev/null 2>&1; }

svc_came_up()
{
	local i=0
	sleep 1
	while [ $i -lt 5 ]; do
		nfq_up && return 0
		sleep 1
		i=$((i + 1))
	done
	return 1
}

is_armed()
{
	[ -f "$PREV" ] && [ -f "$DEADLINE" ]
}

stop_watchdog()
{
	local pid
	[ -f "$WD_PID" ] || return 0
	pid=$( cat "$WD_PID" 2>/dev/null )
	[ -n "$pid" ] && [ "$pid" != "$PPID" ] && [ "$pid" != "$$" ] && kill "$pid" 2>/dev/null
	rm -f "$WD_PID"
}

set_last()
{
	echo "$( date '+%Y-%m-%d %H:%M:%S' ) $*" > "$LAST"
	zap_log "safe-apply: $*"
}

LOCK="$SD/lock"
lock_take()
{
	local i=0 p
	while ! mkdir "$LOCK" 2>/dev/null; do
		p=$( cat "$LOCK/pid" 2>/dev/null )
		if { [ -n "$p" ] && ! kill -0 "$p" 2>/dev/null; } || { [ -z "$p" ] && [ $i -ge 5 ]; }; then
			rm -rf "$LOCK"
			continue
		fi
		i=$((i + 1))
		[ $i -ge 120 ] && { echo "ERROR: another apply of the settings is still running"; exit 15; }
		sleep 1
	done
	echo $$ > "$LOCK/pid"
	trap 'rm -rf "$LOCK"' EXIT
	trap 'exit 1' INT TERM
}

svc_action()
{
	local action=$1
	[ -x "$ZAPRET_INITD" ] || { echo "WARNING: $ZAPRET_INITD missing, service action skipped"; return 0; }
	case "$action" in
		start)   "$ZAPRET_INITD" start ;;
		restart) "$ZAPRET_INITD" restart ;;
		*)       return 0 ;;
	esac
}

do_rollback()
{
	local reason=$1
	is_armed || { echo "nothing to roll back"; return 1; }
	[ "$reason" = "auto" ] || stop_watchdog
	rm -f "$WD_PID"
	cp -f "$PREV" "$ZAPRET_CONFIG"
	import_cfg_from_file
	rm -f "$PREV" "$DEADLINE"
	if [ -x "$ZAPRET_INITD" ] && "$ZAPRET_INITD" running >/dev/null 2>&1; then
		svc_action restart >/dev/null 2>&1
	fi
	if [ "$reason" = "auto" ]; then
		set_last "rolled back automatically: the change was not confirmed in time"
	else
		set_last "rolled back on request"
	fi
	echo "rolled back to the previous settings"
	return 0
}

hist_save()
{
	local t last
	[ -s "$ZAPRET_CONFIG" ] || return 0
	mkdir -p "$HIST" || return 0
	t=$( date +%s )
	last=$( hist_newest )
	[ -n "$last" ] && { last=$( basename "$last" .conf ); [ "$last" -ge "$t" ] 2>/dev/null && t=$((last + 1)); }
	cp -f "$ZAPRET_CONFIG" "$HIST/$t.conf"
	ls "$HIST"/*.conf 2>/dev/null | sort -r | tail -n +$(( HIST_KEEP + 1 )) | while read -r f; do rm -f "$f"; done
}

hist_newest() { ls "$HIST"/*.conf 2>/dev/null | sort -r | head -n 1; }

decl_sync()
{
	local o n
	o=$( uci -q get $ZAPRET_CFG_SEC.NFQWS2_OPT ) || return 0
	o=$( printf '%s\n' "$o" | sed '/./,$!d' )
	[ -n "$o" ] || return 0
	n=$( printf '%s\n' "$o" | decl_fix | sed '/./,$!d' )
	[ -n "$n" ] && [ "$n" != "$o" ] || return 0
	uci set "$ZAPRET_CFG_SEC.NFQWS2_OPT=
$n
" && uci commit $ZAPRET_CFG_NAME && echo "NFQWS2_OPT: blob and Lua declarations brought in line with the strategies"
}

hist_date() { date -d "@$( basename "$1" .conf )" '+%Y-%m-%d %H:%M:%S' 2>/dev/null || basename "$1" .conf; }

hist_rollback()
{
	local f
	f=$( hist_newest )
	[ -n "$f" ] || { echo "no previous config saved"; return 1; }
	if [ -x "$ZAPRET_BASE/nfq2/nfqws2" ] && ! "$EXE_DIR/check-opt.sh" -c "$f" > "$SD/rollback.log" 2>&1; then
		echo "ERROR: this nfqws2 refuses the previous config, nothing was changed:"
		grep -iE 'error|not exist|invalid|FAIL' "$SD/rollback.log" | head -n 3
		return 11
	fi
	cp -f "$f" "$ZAPRET_CONFIG"
	import_cfg_from_file
	rm -f "$f"
	if [ -x "$ZAPRET_INITD" ] && "$ZAPRET_INITD" running >/dev/null 2>&1; then
		svc_action restart >/dev/null 2>&1
	fi
	"$EXE_DIR/chgcheck.sh" clear
	set_last "rolled back to the config of $( hist_date "$f" )"
	echo "rolled back to the config of $( hist_date "$f" )"
	return 0
}

EXTRA_DIR=${SAFEAPPLY_EXTRA_DIR:-/etc/zapret2-luci}
EXTRA_FILES="ui-prefs.json fastfail.modes skipcache.modes fastfail.byhand fastfail.hand fastfail.self fastfail.winon fastfail.synon skipcache.hide skipcache.noopen pin.off ytauto.off"

extras_save()
{
	local n
	uci export $ZAPRET_CFG_NAME > "$1.uci" 2>/dev/null || rm -f "$1.uci"
	rm -rf "$1.d"; mkdir -p "$1.d"
	for n in $EXTRA_FILES; do
		[ -f "$EXTRA_DIR/$n" ] && cp -f "$EXTRA_DIR/$n" "$1.d/$n"
	done
	return 0
}

extras_differ()
{
	local n
	[ -s "$1.uci" ] || return 1
	uci export $ZAPRET_CFG_NAME 2>/dev/null | cmp -s - "$1.uci" || return 0
	for n in $EXTRA_FILES; do
		if [ -f "$1.d/$n" ]; then cmp -s "$1.d/$n" "$EXTRA_DIR/$n" || return 0
		elif [ -f "$EXTRA_DIR/$n" ]; then return 0; fi
	done
	return 1
}

extras_restore()
{
	local n
	[ -s "$1.uci" ] || return 0
	uci import $ZAPRET_CFG_NAME < "$1.uci" 2>/dev/null && uci commit $ZAPRET_CFG_NAME
	[ -d "$1.d" ] || return 0
	mkdir -p "$EXTRA_DIR"
	for n in $EXTRA_FILES; do
		if [ -f "$1.d/$n" ]; then cp -f "$1.d/$n" "$EXTRA_DIR/$n"; else rm -f "$EXTRA_DIR/$n"; fi
	done
	return 0
}

mkdir -p "$SD"

case "$1" in
	apply)
		tmo=$2
		action=${3:-restart}
		case "$tmo" in ''|*[!0-9]*) echo "ERROR: timeout must be a number"; exit 2 ;; esac
		[ "$tmo" -le 3600 ] || { echo "ERROR: timeout must be <= 3600"; exit 2; }
		case "$action" in start|restart|sync|reload|auto) ;; *) echo "ERROR: action must be start, restart, sync, reload or auto"; exit 2 ;; esac
		lock_take
		auto=
		was_up=0; nfq_up && was_up=1
		if [ "$action" = reload ] || [ "$action" = auto ]; then
			[ "$action" = auto ] && auto=1
			if [ $was_up = 1 ]; then action=restart; else action=sync; fi
			echo "reload: $action"
		fi

		if at_running; then
			[ -n "$auto" ] && zap_log "safe-apply: the settings changed while the strategy selection runs - not applied; apply them after it (Service: Restart)"
			echo "ERROR: automatic strategy selection is running, apply after it finishes or abort it"
			exit 13
		fi
		if [ ! -x "$ZAPRET_BASE/nfq2/nfqws2" ]; then
			"$EXE_DIR/sync_config.sh"
			exit $?
		fi

		decl_sync
		rm -f "$CAND"
		"$EXE_DIR/sync_config.sh" -o "$CAND" || { echo "ERROR: cannot build the new config"; exit 10; }

		changed=1
		[ -s "$ZAPRET_CONFIG" ] && cmp -s "$CAND" "$ZAPRET_CONFIG" && changed=0

		if [ $changed = 1 ]; then
			echo "validating the new settings..."
			if ! "$EXE_DIR/check-opt.sh" -c "$CAND"; then
				rm -f "$CAND"
				set_last "rejected: the new settings did not pass the check, nothing was applied"
				echo "ERROR: the new settings were NOT applied, the service keeps the previous ones"
				exit 11
			fi
			if ! is_armed && [ -s "$ZAPRET_CONFIG" ]; then
				cp -f "$ZAPRET_CONFIG" "$PREV"
				hist_save
			fi
			chg=
			if [ $was_up = 1 ] && [ "$action" != sync ]; then "$EXE_DIR/chgcheck.sh" before; chg=1; fi
		fi
		rm -f "$CAND"

		"$EXE_DIR/sync_config.sh" || { echo "ERROR: sync_config.sh failed"; exit 12; }
		if [ $changed = 0 ] && [ -n "$auto" ]; then
			echo "settings unchanged, nothing restarted"
			exit 0
		fi
		held=
		if [ $was_up = 1 ] && [ "$action" != sync ] && pk_on && [ -x "$PK_SCRIPT" ]; then "$PK_SCRIPT" hold on && held=1; fi
		svc_action "$action"
		if [ -n "$held" ]; then
			i=0
			while ! nfq_up && [ $i -lt 10 ]; do sleep 1; i=$((i + 1)); done
			"$PK_SCRIPT" hold off
		fi

		if [ $changed = 1 ] && [ $was_up = 1 ] && [ "$action" != sync ] && [ -s "$PREV" ] && ! svc_came_up; then
			stop_watchdog
			cp -f "$PREV" "$ZAPRET_CONFIG"
			import_cfg_from_file
			rm -f "$PREV" "$DEADLINE"
			f=$( hist_newest )
			[ -n "$f" ] && cmp -s "$f" "$ZAPRET_CONFIG" && rm -f "$f"
			svc_action restart >/dev/null 2>&1
			"$EXE_DIR/chgcheck.sh" clear
			set_last "rolled back: nfqws2 did not start with the new settings"
			echo "ERROR: nfqws2 did not start with the new settings; the previous ones are back"
			exit 14
		fi

		if [ $changed = 0 ]; then
			echo "settings unchanged"
			is_armed && echo "state: armed left=$(( $( cat "$DEADLINE" ) - $( now ) ))"
			exit 0
		fi
		if [ "$tmo" = 0 ] || [ ! -f "$PREV" ] || [ "$action" = "sync" ]; then
			rm -f "$PREV" "$DEADLINE"
			stop_watchdog
			set_last "applied"
			echo "applied"
			[ -n "$chg" ] && "$EXE_DIR/chgcheck.sh" start
			exit 0
		fi

		stop_watchdog
		echo $(( $( now ) + tmo )) > "$DEADLINE"
		start-stop-daemon -S -b -m -p "$WD_PID" -x /bin/sh -- -c \
			"sleep $tmo; exec '$EXE_DIR/safe-apply.sh' rollback auto" || {
			echo "WARNING: cannot start the rollback watchdog, the change is kept"
			rm -f "$PREV" "$DEADLINE"
			exit 0
		}
		set_last "applied, waiting for confirmation (${tmo} s)"
		echo "applied; rollback in $tmo s unless confirmed"
		echo "state: armed left=$tmo"
		exit 0
		;;

	confirm)
		if is_armed; then
			stop_watchdog
			rm -f "$PREV" "$DEADLINE"
			set_last "confirmed"
			echo "confirmed"
		else
			echo "nothing to confirm"
		fi
		exit 0
		;;

	rollback)
		if is_armed; then
			do_rollback "$2"
		else
			hist_rollback
		fi
		exit $?
		;;

	save)
		name=$2
		echo "$name" | grep -qE '^[A-Za-z0-9 _.,:+()-]{1,40}$' || { echo "ERROR: the name: 1-40 letters, digits, spaces and _.,:+-()"; exit 2; }
		[ -s "$ZAPRET_CONFIG" ] || { echo "ERROR: no config to save"; exit 1; }
		mkdir -p "$SAVED" || exit 1
		n=$( ls "$SAVED"/*.conf 2>/dev/null | wc -l )
		[ "$n" -ge $SAVED_MAX ] && { echo "ERROR: $SAVED_MAX configs are saved already, delete one first"; exit 3; }
		t=$( date +%s )
		while [ -f "$SAVED/$t.conf" ]; do t=$((t + 1)); done
		cp -f "$ZAPRET_CONFIG" "$SAVED/$t.conf" && printf '%s\n' "$name" > "$SAVED/$t.name" || exit 1
		extras_save "$SAVED/$t"
		echo "saved as \"$name\""
		exit 0
		;;

	saved)
		f=$( hist_newest )
		[ -n "$f" ] && echo "prev|$( basename "$f" .conf )|$( hist_date "$f" )|"
		for f in $( ls "$SAVED"/*.conf 2>/dev/null | sort ); do
			echo "saved|$( basename "$f" .conf )|$( hist_date "$f" )|$( head -n 1 "${f%.conf}.name" 2>/dev/null )"
		done
		exit 0
		;;

	restore)
		case "$2" in ''|*[!0-9]*) echo "ERROR: bad id"; exit 2 ;; esac
		f="$SAVED/$2.conf"
		[ -s "$f" ] || { echo "ERROR: no such saved config"; exit 1; }
		is_armed && { echo "ERROR: an apply is waiting for confirmation"; exit 13; }
		at_running &&
			{ echo "ERROR: automatic strategy selection is running"; exit 13; }
		if ! "$EXE_DIR/check-opt.sh" -c "$f" > "$SD/restore.log" 2>&1; then
			echo "ERROR: this nfqws2 refuses the saved config, nothing was changed:"
			grep -iE 'error|not exist|invalid|FAIL' "$SD/restore.log" | head -n 3
			exit 11
		fi
		name=$( head -n 1 "$SAVED/$2.name" 2>/dev/null )
		if cmp -s "$f" "$ZAPRET_CONFIG" && ! extras_differ "$SAVED/$2"; then echo "\"$name\" is the config in use already"; exit 0; fi
		hist_save
		extras_restore "$SAVED/$2"
		cp -f "$f" "$ZAPRET_CONFIG"
		import_cfg_from_file
		[ -x "$EXE_DIR/devices.sh" ] && "$EXE_DIR/devices.sh" apply >/dev/null 2>&1
		if [ -x "$ZAPRET_INITD" ] && "$ZAPRET_INITD" running >/dev/null 2>&1; then
			svc_action restart >/dev/null 2>&1
		fi
		set_last "restored the saved config \"$name\""
		echo "restored \"$name\"; the config it replaced can be rolled back"
		exit 0
		;;

	delete)
		case "$2" in ''|*[!0-9]*) echo "ERROR: bad id"; exit 2 ;; esac
		[ -f "$SAVED/$2.conf" ] || { echo "ERROR: no such saved config"; exit 1; }
		rm -f "$SAVED/$2.conf" "$SAVED/$2.name" "$SAVED/$2.uci"
		rm -rf "$SAVED/$2.d"
		echo "deleted"
		exit 0
		;;

	opt)
		[ -f "$2" ] || { echo "usage: safe-apply.sh opt <file>"; exit 2; }
		new=$( cat "$2" )
		[ -n "$new" ] || { echo "ERROR: empty NFQWS2_OPT"; exit 2; }
		case "$new" in
			*\"*|*\`*|*\$*) echo "ERROR: NFQWS2_OPT must not contain \" \` or \$ (the config is a shell file)"; exit 2 ;;
		esac
		had=1; old=$( uci -q get $ZAPRET_CFG_SEC.NFQWS2_OPT ) || had=0
		uci set "$ZAPRET_CFG_SEC.NFQWS2_OPT=
$new
" && uci commit $ZAPRET_CFG_NAME || { echo "ERROR: cannot write NFQWS2_OPT"; exit 12; }
		"$0" apply 0 reload
		rc=$?
		if [ $rc != 0 ]; then
			if [ $had = 1 ]; then uci set "$ZAPRET_CFG_SEC.NFQWS2_OPT=$old"; else uci -q delete $ZAPRET_CFG_SEC.NFQWS2_OPT; fi
			uci commit $ZAPRET_CFG_NAME
			echo "NFQWS2_OPT is left as it was"
		fi
		exit $rc
		;;

	debug)
		case "$2" in 0|1) ;; *) echo "usage: safe-apply.sh debug <0|1>"; exit 2 ;; esac
		old=$( uci -q get $ZAPRET_CFG_SEC.DAEMON_LOG_ENABLE )
		uci set $ZAPRET_CFG_SEC.DAEMON_LOG_ENABLE=$2
		[ -n "$( uci -q get $ZAPRET_CFG_SEC.DAEMON_LOG_SIZE_MAX )" ] || uci set $ZAPRET_CFG_SEC.DAEMON_LOG_SIZE_MAX=2000
		uci commit $ZAPRET_CFG_NAME
		"$0" apply 0 reload
		rc=$?
		if [ $rc != 0 ]; then
			if [ -n "$old" ]; then uci set $ZAPRET_CFG_SEC.DAEMON_LOG_ENABLE=$old; else uci -q delete $ZAPRET_CFG_SEC.DAEMON_LOG_ENABLE; fi
			uci commit $ZAPRET_CFG_NAME
			echo "the debug log switch is left as it was"
		fi
		exit $rc
		;;

	status)
		if is_armed; then
			left=$(( $( cat "$DEADLINE" ) - $( now ) ))
			[ $left -lt 0 ] && left=0
			echo "state: armed left=$left"
		else
			echo "state: idle"
		fi
		[ -f "$LAST" ] && echo "last: $( cat "$LAST" )"
		n=$( ls "$HIST"/*.conf 2>/dev/null | wc -l )
		echo "history: $n"
		[ "$n" -gt 0 ] && echo "prev: $( hist_date "$( hist_newest )" )"
		exit 0
		;;

	*)
		echo "usage: safe-apply.sh opt <file> | debug <0|1> | apply <timeout> [start|restart|sync|reload] | confirm | rollback | status | save <name> | saved | restore <id> | delete <id>"
		exit 2
		;;
esac
