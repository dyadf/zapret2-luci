#!/bin/sh

EXE_DIR=$(cd "$(dirname "$0")" 2>/dev/null || exit 1; pwd)

[ -f "$EXE_DIR/comfunc.sh" ] || { echo "ERROR: file $EXE_DIR/comfunc.sh not found!"; exit 1; }
. $EXE_DIR/comfunc.sh

CONFIGS_SYNC=0
[ "$1" = "sync" ] && CONFIGS_SYNC=1

cfg_sec_name="$( uci -q get $ZAPRET_CFG_NAME.config )"

if [ -z "$cfg_sec_name" ]; then
	zap_log "renew-cfg: creating $ZAPRET_CFG"
	create_default_cfg
	if import_cfg_from_file; then
		zap_log "renew-cfg: imported current values from $ZAPRET_CONFIG"
	else
		zap_log "renew-cfg: $ZAPRET_CONFIG not found, using default values"
		CONFIGS_SYNC=1
	fi
	nfq_manual_migrate fresh
else
	merge_cfg_with_def_values
fi
import_missing_params
nfq_manual_migrate

for k in NFQWS2_PORTS_TCP_KEEPALIVE NFQWS2_PORTS_UDP_KEEPALIVE; do
	v="$( uci -q get $ZAPRET_CFG_SEC.$k )"
	if [ -z "$( echo "$v" | tr -d ' 	' )" ]; then
		uci set $ZAPRET_CFG_SEC.$k=0
		uci commit $ZAPRET_CFG_NAME
	fi
done

[ ! -f "$ZAPRET_CONFIG" ] && CONFIGS_SYNC=1

if [ "$CONFIGS_SYNC" = "1" ]; then
	$LUCI_DIR/sync_config.sh
else
	apply_cron_tasks
fi

exit 0
