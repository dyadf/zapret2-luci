#!/bin/sh

EXE_DIR=$(cd "$(dirname "$0")" 2>/dev/null || exit 1; pwd)

[ -f "$EXE_DIR/comfunc.sh" ] || { echo "ERROR: file $EXE_DIR/comfunc.sh not found!"; exit 1; }
. $EXE_DIR/comfunc.sh

cfg_run_on_boot="$( uci -q get $ZAPRET_CFG_SEC.run_on_boot )"

opt_flags=${1:--}
opt_strat=$2

if echo "$opt_flags" | grep -q "(reset_ipset)"; then
	restore_all_ipset_cfg
fi

if echo "$opt_flags" | grep -q "(erase_autohostlist)"; then
	: > $ZAPRET_BASE/ipset/zapret-hosts-auto.txt
	: > $ZAPRET_BASE/ipset/zapret-hosts-auto-debug.log
fi

if echo "$opt_flags" | grep -q "(skip_base)"; then
	set_cfg_default_values "$opt_flags" "$opt_strat"
else
	create_default_cfg "$opt_flags" "$opt_strat"
fi

if [ "$cfg_run_on_boot" = "1" ]; then
	uci set $ZAPRET_CFG_SEC.run_on_boot=1
	uci commit $ZAPRET_CFG_NAME
fi

ZAPRET_SYNC_CONFIG=0
[ "$opt_flags" = "sync" ] && ZAPRET_SYNC_CONFIG=1
echo "$opt_flags" | grep -q "(sync)" && ZAPRET_SYNC_CONFIG=1

if [ "$ZAPRET_SYNC_CONFIG" = "1" ]; then
	"$EXE_DIR/safe-apply.sh" apply 0 reload || exit $?
fi

exit 0
