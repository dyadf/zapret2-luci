#!/bin/sh

EXE_DIR=$(cd "$(dirname "$0")" 2>/dev/null || exit 1; pwd)
[ -f "$EXE_DIR/comfunc.sh" ] || { echo "ERROR: file $EXE_DIR/comfunc.sh not found!"; exit 1; }
. $EXE_DIR/comfunc.sh

die() { echo "ERROR: $*" >&2; exit 2; }

tmp_path()
{
	case "$1" in
		/tmp/zapret2*) ;;
		*) return 1 ;;
	esac
	echo "${1#/tmp/}" | grep -qE '^zapret2(\.d/)?[A-Za-z0-9_+-][A-Za-z0-9_.+-]*$'
}

edit_path()
{
	case "$1" in
		*..*|*//*) return 1 ;;
		"$ZAPRET_BASE"/ipset/*|"$ZAPRET_BASE"/init.d/openwrt/custom.d/*) ;;
		*) return 1 ;;
	esac
	echo "${1##*/}" | grep -qE '^[A-Za-z0-9_.+-]+$' || return 1
	case "${1%/*}" in
		"$ZAPRET_BASE"/ipset|"$ZAPRET_BASE"/init.d/openwrt/custom.d) return 0 ;;
	esac
	return 1
}

case "$1" in
	ps)
		busybox ps
		;;
	release)
		cat /etc/openwrt_release
		;;
	pkgs)
		if command -v apk >/dev/null 2>&1; then
			apk list -I "*$ZAPRET_CFG_NAME*"
		else
			opkg list-installed "*$ZAPRET_CFG_NAME*"
		fi
		;;
	strats)
		awk -F'"' '/if \[ "\$strat" = "/ { print $4 }' "$EXE_DIR/def-cfg.sh"
		;;
	logs)
		ls /tmp 2>/dev/null | grep -E "^$ZAPRET_CFG_NAME\+[A-Za-z0-9_.+-]*\.log$" | sed 's|^|/tmp/|'
		;;
	cat)
		tmp_path "$2" || die "not a scratch file of the pages: $2"
		cat "$2"
		;;
	tail)
		tmp_path "$2" || die "not a scratch file of the pages: $2"
		case "$3" in ''|*[!0-9]*) die "usage: ui-helper.sh tail <file> <lines>" ;; esac
		[ -f "$2" ] || exit 0
		wc -l < "$2" | tr -d ' '
		tail -n "$3" "$2"
		;;
	rm)
		shift
		for f in "$@"; do tmp_path "$f" || die "not a scratch file of the pages: $f"; done
		rm -f "$@"
		;;
	put)
		edit_path "$2" || die "not a file the settings page edits: $2"
		case "$3" in
			new)    printf '%s' "$4" > "$2.tmp" ;;
			append) printf '%s' "$4" >> "$2.tmp" ;;
			*)      die "usage: ui-helper.sh put <file> <new|append> <text>" ;;
		esac
		;;
	commit)
		edit_path "$2" || die "not a file the settings page edits: $2"
		[ -f "$2.tmp" ] || die "nothing to commit for $2"
		case "$3" in
			''|644) chmod 644 "$2.tmp" ;;
			755)    chmod 755 "$2.tmp" ;;
			*)      rm -f "$2.tmp"; die "mode must be 644 or 755" ;;
		esac
		mv -f "$2.tmp" "$2"
		;;
	drop)
		edit_path "$2" || die "not a file the settings page edits: $2"
		rm -f "$2.tmp"
		;;
	*)
		die "usage: ui-helper.sh ps | release | pkgs | strats | logs | cat <file> | tail <file> <n> | rm <file>... | put <file> <new|append> <text> | commit <file> [mode] | drop <file>"
		;;
esac
