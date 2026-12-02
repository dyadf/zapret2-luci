#!/bin/sh

EXE_DIR=$(cd "$(dirname "$0")" 2>/dev/null || exit 1; pwd)
[ -f "$EXE_DIR/comfunc.sh" ] || { echo "ERROR: file $EXE_DIR/comfunc.sh not found!"; exit 1; }
. $EXE_DIR/comfunc.sh

NFQWS2_BIN="$ZAPRET_BASE/nfq2/nfqws2"
CFG="$ZAPRET_CONFIG"
TXT=
PRINT=

while getopts "c:t:p" opt; do
	case $opt in
		p) PRINT=1 ;;
		c) CFG="$OPTARG" ;;
		t) TXT="$OPTARG" ;;
		*) echo "ERROR: bad arguments"; echo "RESULT: FAIL args"; exit 2 ;;
	esac
done

fail()
{
	echo "RESULT: FAIL $1"
	rm -rf "$WORK"
	exit ${2:-1}
}

WORK=/tmp/zapret2.d/optcheck.$$
rm -rf "$WORK"
mkdir -p "$WORK" || { echo "RESULT: FAIL tmpdir"; exit 1; }

[ -x "$NFQWS2_BIN" ] || { echo "ERROR: $NFQWS2_BIN not found"; fail install; }
[ -f "$ZAPRET_BASE/init.d/openwrt/functions" ] || { echo "ERROR: zapret2 init functions not found"; fail install; }
[ -s "$CFG" ] || { echo "ERROR: config $CFG not found"; fail config; }

cp -f "$CFG" "$WORK/config"
if [ -n "$TXT" ]; then
	[ -f "$TXT" ] || { echo "ERROR: $TXT not found"; fail args; }
	value=$( sed '/^[[:blank:]]*#/d' "$TXT" | tr '\r\n\t' '   ' )
	case "$value" in
		*\"*|*\`*|*\$*) echo "ERROR: NFQWS2_OPT must not contain \" \` or \$ (the config is a shell file)"; fail syntax ;;
	esac
	cfg_file_set_param "$WORK/config" NFQWS2_OPT "$value" str || fail config
fi
is_valid_config "$WORK/config" || { echo "ERROR: the config is not a valid shell file"; fail config; }

if ! cfg_file_get_param "$WORK/config" NFQWS2_OPT | opt_new_check > "$WORK/new.log"; then
	sed 's/^/ERROR: /' "$WORK/new.log"
	fail new
fi
if ! cfg_file_get_param "$WORK/config" NFQWS2_OPT | opt_blob_check > "$WORK/blob.log"; then
	sed '/^WARNING/!s/^/ERROR: /' "$WORK/blob.log"
	fail blob
fi
cat "$WORK/blob.log"

(
	ZAPRET_RW="$ZAPRET_BASE"
	ZAPRET_CONFIG="$WORK/config"
	. "$ZAPRET_BASE/init.d/openwrt/functions" >/dev/null 2>&1 || exit 3
	contains() { case "$1" in *"$2"*) return 0 ;; esac; return 1; }
	if [ "$NFQWS2_ENABLE" != "1" ]; then
		echo "-" > "$WORK/cmdline"
		exit 0
	fi
	opt="--qnum=$QNUM $NFQWS2_OPT"
	filter_apply_hostlist_target opt
	luaopt=
	for f in zapret-lib zapret-antidpi zapret-auto; do
		luaopt="$luaopt --lua-init=@$ZAPRET_BASE/lua/$f.lua"
	done
	echo "--user=$WS_USER --fwmark=$DESYNC_MARK$luaopt $opt" > "$WORK/cmdline"
) || { echo "ERROR: cannot load the zapret2 init functions"; fail config; }

CMDLINE=$( cat "$WORK/cmdline" )
if [ "$CMDLINE" = "-" ]; then
	echo "NFQWS2_ENABLE is off: nfqws2 is not started, nothing to check"
	echo "RESULT: OK"
	rm -rf "$WORK"
	exit 0
fi

case " $CMDLINE " in
	*" --daemon"*|*" --pidfile"*|*" --qnum="*" --qnum="*)
		echo "ERROR: --daemon, --pidfile and a second --qnum are set by the init script"
		fail syntax
		;;
esac

profiles=$( echo "$CMDLINE" | grep -o -- '--new' | wc -l )
echo "profiles: $(( profiles + 1 ))"

set -f
echo "--- nfqws2 --dry-run ---"
run_limited 20 "$NFQWS2_BIN" --dry-run $CMDLINE > "$WORK/dry.log" 2>&1
rc=$?
grep '^WARNING' "$WORK/dry.log" | head -n 5
grep -v -e '^[[:blank:]]*$' -e '^WARNING' "$WORK/dry.log" | tail -n 15
if [ $rc != 0 ]; then
	echo "nfqws2 --dry-run exit code $rc"
	fail dry-run
fi

echo "--- nfqws2 --intercept=0 (Lua init) ---"
run_limited 30 "$NFQWS2_BIN" --intercept=0 $CMDLINE > "$WORK/lua.log" 2>&1
rc=$?
set +f
grep -iE 'error|not exist|invalid|bad |unknown|cannot|failed' "$WORK/lua.log" | head -n 20 > "$WORK/lua.err"
cat "$WORK/lua.err"
tail -n 1 "$WORK/lua.log" | grep -vxF -f "$WORK/lua.err"
if [ $rc != 0 ]; then
	echo "nfqws2 --intercept=0 exit code $rc"
	fail lua
fi

[ -n "$PRINT" ] && echo "CMDLINE: $CMDLINE"
echo "RESULT: OK"
rm -rf "$WORK"
exit 0
