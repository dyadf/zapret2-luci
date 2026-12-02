#!/bin/sh

EXE_DIR=$(cd "$(dirname "$0")" 2>/dev/null || exit 1; pwd)

[ -f "$EXE_DIR/comfunc.sh" ] || { echo "ERROR: file $EXE_DIR/comfunc.sh not found!"; exit 1; }
. $EXE_DIR/comfunc.sh

sync_param()
{
	local param=$1
	local vtype=$2
	local value
	value="$( uci -q get $ZAPRET_CFG_SEC.$param )" || return 0
	if [ "$value" = "$TAB" ]; then
		value=""
	fi
	case "$param" in
		NFQWS2_PORTS_TCP_KEEPALIVE|NFQWS2_PORTS_UDP_KEEPALIVE)
			[ "$value" = "0" ] && value=""
			;;
		NFQWS2_OPT)
			[ -n "$value" ] && value=$( echo "$value" | sed '/^[[:blank:]]*#/d' )
			if [ -n "$( dev_strats )" ]; then
				value=$( printf '%s\n' "$value" | dev_opt_inject | decl_fix )
			fi
			if [ -n "$value" ] && pk_active; then
				value=$( printf '%s\n' "$value" | pk_opt_inject )
			fi
			;;
	esac
	value=$( printf '%s' "$value" | tr '\r\n\t' '   ' )
	if [ "$vtype" = str ]; then
		case "$value" in
			*\"*|*\`*|*\$*|*\\) echo "ERROR: $param: \" \` \$ and a trailing \\ are not allowed (the config is a shell file)"; SYNC_ERR=$(( SYNC_ERR + 1 )); return 0 ;;
		esac
	else
		case "$value" in
			*[!A-Za-z0-9_.,:/+-]*) echo "ERROR: $param: only letters, digits and _.,:/+- are allowed (the config is a shell file)"; SYNC_ERR=$(( SYNC_ERR + 1 )); return 0 ;;
		esac
	fi
	cfg_file_set_param "$ZAPRET_CONFIG" "$param" "$value" "$vtype"
	SYNC_ERR=$(( SYNC_ERR + $? ))
}

SYNC_ERR=0
OUT_FILE=
if [ "$1" = "-o" ]; then
	OUT_FILE="$2"
	[ -n "$OUT_FILE" ] || { echo "ERROR: -o needs a file name"; exit 2; }
fi

if [ -n "$OUT_FILE" ]; then
	if [ -s "$ZAPRET_CONFIG" ]; then
		cp -f "$ZAPRET_CONFIG" "$OUT_FILE"
	elif [ -f "$ZAPRET_CONFIG_DEF" ]; then
		cp -f "$ZAPRET_CONFIG_DEF" "$OUT_FILE"
	else
		echo "ERROR: zapret2 is not installed ($ZAPRET_CONFIG_DEF missing)"
		exit 1
	fi
	ZAPRET_CONFIG_NEW="$OUT_FILE"
elif [ ! -s "$ZAPRET_CONFIG" ]; then
	if [ ! -f "$ZAPRET_CONFIG_DEF" ]; then
		zap_log "sync_config: zapret2 is not installed yet ($ZAPRET_CONFIG_DEF missing), config not written"
		apply_cron_tasks
		exit 0
	fi
	cp -f "$ZAPRET_CONFIG_DEF" "$ZAPRET_CONFIG"
fi

[ -z "$OUT_FILE" ] && cp -f "$ZAPRET_CONFIG" "$ZAPRET_CONFIG_NEW"

ZAPRET_CONFIG__SAVED="$ZAPRET_CONFIG"
ZAPRET_CONFIG="$ZAPRET_CONFIG_NEW"

sync_param FWTYPE
sync_param POSTNAT
sync_param FLOWOFFLOAD
sync_param INIT_APPLY_FW
sync_param DISABLE_IPV4
sync_param DISABLE_IPV6
sync_param FILTER_TTL_EXPIRED_ICMP
sync_param MODE_FILTER
sync_param DISABLE_CUSTOM
sync_param WS_USER str
sync_param DAEMON_LOG_ENABLE
sync_param DAEMON_LOG_SIZE_MAX
sync_param DAEMON_LOG_FILE str

sync_param AUTOHOSTLIST_INCOMING_MAXSEQ
sync_param AUTOHOSTLIST_RETRANS_MAXSEQ
sync_param AUTOHOSTLIST_RETRANS_RESET
sync_param AUTOHOSTLIST_RETRANS_THRESHOLD
sync_param AUTOHOSTLIST_FAIL_THRESHOLD
sync_param AUTOHOSTLIST_FAIL_TIME
sync_param AUTOHOSTLIST_UDP_IN
sync_param AUTOHOSTLIST_UDP_OUT
sync_param AUTOHOSTLIST_DEBUGLOG

if pk_on && [ ! -s "$PK_HOSTS" ] && [ -x "$PK_SCRIPT" ]; then "$PK_SCRIPT" build >/dev/null 2>&1; fi
sync_auto_params
sync_param DESYNC_MARK
sync_param DESYNC_MARK_POSTNAT
sync_param FILTER_MARK str

sync_ports_from_opt
sync_param NFQWS2_ENABLE
sync_param NFQWS2_PORTS_TCP str
sync_param NFQWS2_PORTS_UDP str
sync_param NFQWS2_TCP_PKT_OUT str
sync_param NFQWS2_TCP_PKT_IN str
sync_param NFQWS2_UDP_PKT_OUT str
sync_param NFQWS2_UDP_PKT_IN str
sync_param NFQWS2_PORTS_TCP_KEEPALIVE str
sync_param NFQWS2_PORTS_UDP_KEEPALIVE str
sync_param NFQWS2_OPT str

ZAPRET_CONFIG="$ZAPRET_CONFIG__SAVED"

if [ -n "$OUT_FILE" ]; then
	[ "$SYNC_ERR" = "0" ] || { echo "ERROR: $SYNC_ERR parameter(s) could not be written"; exit 96; }
	is_valid_config "$OUT_FILE" || { echo "ERROR: generated config is not a valid shell file"; exit 97; }
	exit 0
fi

if [ "$SYNC_ERR" != "0" ]; then
	rm -f "$ZAPRET_CONFIG_NEW"
	zap_log "sync_config: $SYNC_ERR parameter(s) could not be written, changes discarded"
	exit 96
fi

if is_valid_config "$ZAPRET_CONFIG_NEW" ; then
	cp -f "$ZAPRET_CONFIG_NEW" "$ZAPRET_CONFIG"
	rm -f "$ZAPRET_CONFIG_NEW"
else
	rm -f "$ZAPRET_CONFIG_NEW"
	zap_log "sync_config: generated config is not a valid shell file, changes discarded"
	exit 97
fi

apply_cron_tasks

[ -x "$EXE_DIR/devices.sh" ] && "$EXE_DIR/devices.sh" apply >/dev/null 2>&1
[ -x "$EXE_DIR/podkop-srv.sh" ] && "$EXE_DIR/podkop-srv.sh" apply >/dev/null 2>&1

exit 0
