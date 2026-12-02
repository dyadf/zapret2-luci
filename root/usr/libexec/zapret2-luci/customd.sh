#!/bin/sh

EXE_DIR=$(cd "$(dirname "$0")" 2>/dev/null || exit 1; pwd)
[ -f "$EXE_DIR/comfunc.sh" ] || { echo "ERROR: file $EXE_DIR/comfunc.sh not found!"; exit 1; }
. $EXE_DIR/comfunc.sh

EX_DIR="$ZAPRET_BASE/init.d/custom.d.examples.linux"
CD_DIR="$ZAPRET_BASE/init.d/openwrt/custom.d"

[ -d "$EX_DIR" ] || { echo "ERROR: $EX_DIR not found (zapret2 not installed from an upstream release?)"; exit 3; }

describe()
{
	awk '
		NR == 1 && /^#!/ { next }
		/^[[:blank:]]*#/ { sub(/^[[:blank:]]*#+[[:blank:]]*/, ""); if ($0 != "") { d = d (d ? " " : "") $0; n++ } ; if (n >= 4) exit; next }
		/^[[:blank:]]*$/ { if (n) exit; next }
		{ exit }
		END { gsub(/\|/, "/", d); print d }
	' "$1"
}

valid_name()
{
	case "$1" in
		''|*/*|.*) return 1 ;;
	esac
	[ -f "$EX_DIR/$1" ]
}

case "$1" in
	list)
		for f in "$EX_DIR"/*; do
			[ -f "$f" ] || continue
			n=${f##*/}
			st=off
			if [ -f "$CD_DIR/$n" ]; then
				cmp -s "$f" "$CD_DIR/$n" && st=on || st=modified
			fi
			echo "$n|$st|$( describe "$f" )"
		done
		;;
	enable)
		valid_name "$2" || { echo "ERROR: unknown example: $2"; exit 2; }
		mkdir -p "$CD_DIR"
		if [ -f "$CD_DIR/$2" ] && ! cmp -s "$EX_DIR/$2" "$CD_DIR/$2"; then
			echo "ERROR: $CD_DIR/$2 exists and differs from the example, not overwritten"
			exit 4
		fi
		cp -f "$EX_DIR/$2" "$CD_DIR/$2" && chmod 644 "$CD_DIR/$2" || { echo "ERROR: copy failed"; exit 5; }
		zap_log "custom.d: enabled $2"
		echo "enabled $2"
		;;
	disable)
		valid_name "$2" || { echo "ERROR: unknown example: $2"; exit 2; }
		[ -f "$CD_DIR/$2" ] || { echo "$2 is not enabled"; exit 0; }
		if ! cmp -s "$EX_DIR/$2" "$CD_DIR/$2" && [ "$3" != "-f" ]; then
			echo "ERROR: $CD_DIR/$2 was edited, use -f to remove it anyway"
			exit 4
		fi
		rm -f "$CD_DIR/$2"
		zap_log "custom.d: disabled $2"
		echo "disabled $2"
		;;
	preset)
		valid_name "$3" || { echo "ERROR: unknown example: $3"; exit 2; }
		case "$2" in
			on)
				"$0" enable "$3" || exit $?
				uci set $ZAPRET_CFG_SEC.DISABLE_CUSTOM=0
				uci commit $ZAPRET_CFG_NAME
				;;
			off)
				"$0" disable "$3" -f || exit $?
				;;
			*)
				echo "usage: customd.sh preset <on|off> <name>"; exit 2 ;;
		esac
		if pidof nfqws2 >/dev/null 2>&1; then
			"$EXE_DIR/safe-apply.sh" apply 0 restart
		else
			"$EXE_DIR/safe-apply.sh" apply 0 sync
		fi
		exit $?
		;;
	show)
		valid_name "$2" || { echo "ERROR: unknown example: $2"; exit 2; }
		cat "$EX_DIR/$2"
		;;
	*)
		echo "usage: customd.sh list | enable <name> | disable <name> [-f] | show <name> | preset <on|off> <name>"
		exit 2
		;;
esac
exit 0
