#!/bin/sh

EXE_DIR=$(cd "$(dirname "$0")" 2>/dev/null || exit 1; pwd)

[ -f "$EXE_DIR/comfunc.sh" ] || { echo "ERROR: file $EXE_DIR/comfunc.sh not found!"; exit 1; }
. $EXE_DIR/comfunc.sh
. /usr/share/libubox/jshn.sh

SU_REPO=dyadf/zapret2-luci
SU_API="https://api.github.com/repos/$SU_REPO"
SU_DL="https://github.com/$SU_REPO/releases/download"
SU_PUB=/usr/libexec/zapret2-luci/release.pub
SU_PUB2=/usr/libexec/zapret2-luci/release2.pub
SU_TEST=
SU_BREAK=
SU_ETC=/etc/zapret2-luci
[ -f $SU_ETC/selfupdate.test ] && { . $SU_ETC/selfupdate.test; SU_TEST=1; }
SU_ON=$SU_ETC/selfupdate.on
SU_SKIP=$SU_ETC/selfupdate.skip
SU_PREV=$SU_ETC/selfupdate.prev
SU_DIR=/tmp/zapret2.d/su
SU_WORK=$SU_DIR/work
SU_RUN=$SU_DIR/run
SU_LOG=$SU_DIR/log
SU_CHK=$SU_DIR/chk
SU_RES=$SU_DIR/res
SU_PID=$SU_DIR/pid
SU_SPID=$SU_DIR/start.pid
SU_NAMES="luci-app-zapret2 luci-app-zapret2-lite luci-app-zapret2-tools"
SU_UA="luci-app-zapret2"
SU_MARKER="zapret2-luci-selfupdate"

REL_TAG=
REL_ERR=

su_dir()
{
	if [ -L $SU_DIR ] || { [ -e $SU_DIR ] && [ ! -d $SU_DIR ]; }; then rm -f $SU_DIR; fi
	if [ -d $SU_DIR ] && [ "$( ls -ldn $SU_DIR | awk '{ print $3 }' )" != 0 ]; then rm -rf $SU_DIR; fi
	[ -d $SU_DIR ] || mkdir -m 700 $SU_DIR 2>/dev/null
	if [ -L $SU_DIR ] || [ ! -d $SU_DIR ] || [ "$( ls -ldn $SU_DIR | awk '{ print $3 }' )" != 0 ]; then
		echo "ERROR: $SU_DIR is not a directory of root"
		exit 1
	fi
	chmod 700 $SU_DIR
}

pm()
{
	if command -v apk >/dev/null 2>&1; then echo apk; else echo opkg; fi
}

inst_all()
{
	if [ -f /lib/apk/db/installed ]; then
		awk '/^P:/ { n = substr($0, 3) } /^V:/ { if (n ~ /^luci-app-zapret2(-lite|-tools)?$/) print n, substr($0, 3) }' /lib/apk/db/installed
	elif [ -f /usr/lib/opkg/status ]; then
		awk '/^Package: / { n = $2; v = "" } /^Version: / { v = $2 } /^Status: / { if (n ~ /^luci-app-zapret2(-lite|-tools)?$/ && $0 ~ / installed$/) print n, v }' /usr/lib/opkg/status
	fi
}

inst_names()
{
	local n
	for n in $SU_NAMES; do
		inst_all | grep -q "^$n " && printf '%s ' "$n"
	done
}

inst_ver()
{
	inst_all | awk -v n="$1" '$1 == n { print $2; exit }'
}

cur_ver()
{
	local n
	for n in $( inst_names ); do inst_ver "$n"; return; done
}

tag_ok()
{
	echo "$1" | grep -qE '^v[0-9]+(\.[0-9]+){1,3}-r[0-9]+$'
}

vcmp()
{
	echo "$1 $2" | awk '
		function key(v,   r, p) {
			sub(/^v/, "", v); r = 0
			if (match(v, /-r[0-9]+$/)) { r = substr(v, RSTART + 2) + 0; v = substr(v, 1, RSTART - 1) }
			split(v, p, ".")
			return sprintf("k%06d%06d%010d%06d%06d", p[1], p[2], p[3], p[4], r)
		}
		{ a = key($1); b = key($2); if (a < b) print "lt"; else if (a > b) print "gt"; else print "eq" }'
}

asset_name()
{
	if [ "$( pm )" = apk ]; then echo "$1-$2.apk"; else echo "${1}_${2}_all.ipk"; fi
}

say()
{
	echo "$( date '+%Y-%m-%d %H:%M:%S' ) $*"
}

http_get()
{
	local url="$1" out="$2" tmo="${3:-20}" hdr="$SU_WORK/hdr" status proto=
	case "$url" in https://*) proto="--proto =https --proto-redir =https" ;; esac
	mkdir -p "$SU_WORK"
	rm -f "$hdr" "$out"
	curl -sL $proto -D "$hdr" -o "$out" --max-time "$tmo" -A "$SU_UA" "$url" 2>/dev/null
	status=$( grep -i '^HTTP/' "$hdr" 2>/dev/null | tail -n 1 | awk '{print $2}' | tr -d '\r' )
	rm -f "$hdr"
	REL_ERR="${status:-0}"
	[ "$status" = 200 ]
}

rel_get()
{
	local what="$1" body="$SU_WORK/release.json" url keys k name size draft
	REL_TAG=
	REL_ERR=
	mkdir -p "$SU_WORK"
	: > "$SU_WORK/assets"
	if [ "$what" = latest ]; then url="$SU_API/releases/latest"; else url="$SU_API/releases/tags/$what"; fi
	http_get "$url" "$body" || { REL_ERR="http$REL_ERR"; return 1; }
	json_load "$( cat "$body" )" 2>/dev/null || { json_cleanup; rm -f "$body"; REL_ERR=parse; return 1; }
	rm -f "$body"
	json_get_var REL_TAG tag_name
	json_get_var draft draft
	if [ "$draft" = 1 ] || ! tag_ok "$REL_TAG"; then json_cleanup; REL_ERR=tag; REL_TAG=; return 1; fi
	if json_select assets >/dev/null 2>&1; then
		json_get_keys keys
		for k in $keys; do
			json_select "$k" >/dev/null 2>&1 || continue
			json_get_var name name
			json_get_var size size
			echo "$name" | grep -qE '^luci-app-zapret2[A-Za-z0-9._-]*\.(apk|ipk)$' && echo "$name|$size" >> "$SU_WORK/assets"
			json_select ..
		done
	fi
	json_cleanup
	return 0
}

busy()
{
	local p
	at_running && return 0
	p=$( cat /tmp/zapret2.d/blockcheck.pid 2>/dev/null )
	case "$p" in ''|*[!0-9]*) return 1 ;; esac
	kill -0 "$p" 2>/dev/null
}

job_pid()
{
	local p f="${1:-$SU_PID}"
	p=$( cat $f 2>/dev/null )
	case "$p" in ''|*[!0-9]*) return 1 ;; esac
	if kill -0 "$p" 2>/dev/null && tr '\000' ' ' < "/proc/$p/cmdline" 2>/dev/null | grep -q 'selfupd'; then echo "$p"; return 0; fi
	rm -f $f
	return 1
}

result()
{
	echo "$1|$( date +%s )|$2|$3|$4" > $SU_RES
}

pm_install()
{
	local down="$1" rc
	shift
	# Only refresh for a verified upgrade. Recovery must work offline.
	local manager
	manager=$(pm)
	if [ -z "$down" ]; then
		say "Refreshing OpenWrt package lists ($manager update)"
		"$manager" update >/dev/null 2>&1 ||
			say "Some feeds could not be refreshed. Trying the available lists."
	fi
	if [ "$manager" = apk ]; then
		apk add --allow-untrusted --no-network "$@" 2>&1
		rc=$?
		[ $rc = 0 ] || { apk add --allow-untrusted "$@" 2>&1; rc=$?; }
	else
		local unresolved='cannot find dependency|Cannot satisfy the following dependencies|pkg_hash_check_unresolved'
		opkg install $down "$@" > "$SU_WORK/opkg-install" 2>&1
		rc=$?
		cat "$SU_WORK/opkg-install"
		if grep -Eq "$unresolved" "$SU_WORK/opkg-install"; then
			say "ERROR: check the feeds for this OpenWrt release, update package lists and retry."
			SU_REASON=deps
		fi
	fi
	return $rc
}

verify()
{
	local want="$1" was="$2" n v f
	for n in $SU_PKGS; do
		v=$( inst_ver "$n" )
		[ "$v" = "$want" ] || { say "ERROR: $n is ${v:-not installed}, expected $want"; return 1; }
	done
	[ -n "$SU_BREAK" ] && [ "v$want" = "$SU_BREAK" ] && { say "ERROR: the test asked this release to fail"; return 1; }
	for f in $LUCI_DIR/*.sh; do
		sh -n "$f" 2>/dev/null || { say "ERROR: $f does not parse"; return 1; }
	done
	if [ -n "$was" ] && [ -z "$( pidof nfqws2 )" ]; then
		say "zapret2 ran before the update and does not now: starting it"
		$ZAPRET_INITD start >/dev/null 2>&1
		sleep 5
		[ -n "$( pidof nfqws2 )" ] || { say "ERROR: zapret2 does not start"; return 1; }
	fi
	return 0
}

fetch_set()
{
	local ver="$1" n a line size sum f need=0 free got
	SU_FILES=
	for n in $SU_PKGS; do
		a=$( asset_name "$n" "$ver" )
		line=$( grep -F "$a|" "$SU_WORK/assets" | head -n 1 )
		[ -n "$line" ] || { say "ERROR: the release has no file $a"; return 31; }
		size=$( echo "$line" | cut -d'|' -f2 )
		case "$size" in ''|*[!0-9]*) size=0 ;; esac
		need=$(( need + size / 1024 + 1 ))
	done
	free=$( df -k /tmp 2>/dev/null | awk 'NR == 2 { print $4 }' )
	case "$free" in ''|*[!0-9]*) free=0 ;; esac
	[ "$free" -ge $(( need + 2048 )) ] || { say "ERROR: not enough room in /tmp: $free KB free, $(( need + 2048 )) KB needed"; return 32; }
	command -v usign >/dev/null 2>&1 || { say "ERROR: usign is not installed: the signature of the release cannot be checked"; return 36; }
	[ -s "$SU_PUB" ] || { say "ERROR: the key of the plugin is missing ($SU_PUB)"; return 36; }
	http_get "$SU_DL/v$ver/sha256sums" "$SU_WORK/sha256sums" 60 && http_get "$SU_DL/v$ver/sha256sums.sig" "$SU_WORK/sha256sums.sig" 60 ||
		{ say "ERROR: the release has no signed list of checksums (HTTP $REL_ERR)"; return 35; }
	usign -V -q -m "$SU_WORK/sha256sums" -x "$SU_WORK/sha256sums.sig" -p "$SU_PUB" 2>/dev/null ||
		{ [ -s "$SU_PUB2" ] && usign -V -q -m "$SU_WORK/sha256sums" -x "$SU_WORK/sha256sums.sig" -p "$SU_PUB2" 2>/dev/null; } ||
		{ say "ERROR: the list of checksums is not signed with the key of this plugin"; return 35; }
	say "the signature of the release is valid"
	for n in $SU_PKGS; do
		a=$( asset_name "$n" "$ver" )
		line=$( grep -F "$a|" "$SU_WORK/assets" | head -n 1 )
		size=$( echo "$line" | cut -d'|' -f2 )
		sum=$( awk -v n="$a" '$2 == n || $2 == "*" n { print $1; exit }' "$SU_WORK/sha256sums" )
		echo "$sum" | grep -qE '^[0-9a-f]{64}$' || { say "ERROR: the signed list has no checksum for $a"; return 35; }
		f="$SU_WORK/$a"
		say "downloading $a"
		http_get "$SU_DL/v$ver/$a" "$f" 300 || { say "ERROR: cannot download $a (HTTP $REL_ERR)"; return 33; }
		got=$( wc -c < "$f" | tr -d ' ' )
		[ "$( sha256sum "$f" | cut -d' ' -f1 )" = "$sum" ] || { say "ERROR: $a does not match the signed checksum of the release"; return 34; }
		SU_FILES="$SU_FILES $f"
	done
	return 0
}

check_link()
{
	case "$1" in
		route) ip -4 route show default 2>/dev/null | grep -q '^default' ;;
		dns) nslookup -timeout=4 github.com >/dev/null 2>&1 ;;
		*) pidof "$1" >/dev/null 2>&1 ;;
	esac
}

check_health()
{
	local delay item failed
	for delay in 0 2 4 8; do
		[ "$delay" = 0 ] || sleep "$delay"
		failed=
		for item in $baseline; do
			check_link "$item" || failed="$failed $item"
		done
		[ -n "$failed" ] && say "Waiting for:$failed" || return 0
	done
	say "ERROR: lost after installation:$failed"
	return 1
}

install_set()
{
	local ver="$1" files="$2" down=
	[ "$( vcmp "$ver" "$( cur_ver )" )" = lt ] && down=--force-downgrade
	say "installing:$files"
	pm_install "$down" $files
}

do_run()
{
	local target="$1" mode="$2" cur ver was rc
	if job_pid >/dev/null; then say "another update is running"; return 10; fi
	echo $$ > $SU_PID
	trap 'rm -f $SU_PID; rm -rf $SU_WORK' EXIT
	trap 'exit 1' INT TERM
	SU_REASON=pm
	SU_PKGS=$( inst_names )
	cur=$( cur_ver )
	[ -n "$SU_PKGS" ] && [ -n "$cur" ] || { say "ERROR: no package of the plugin is installed"; result 30 "" "" nopkg; return 30; }
	say "===== plugin update ($mode): installed $cur ($SU_PKGS) ====="
	if busy; then say "a strategy selection or Blockcheck is running: not now"; result 11 "$cur" "" busy; return 11; fi
	if ! rel_get "$target"; then
		say "ERROR: the release list is not available ($REL_ERR)"
		echo "$( date +%s )||$REL_ERR" > $SU_CHK
		result 12 "$cur" "" "net:$REL_ERR"
		return 12
	fi
	ver=${REL_TAG#v}
	[ "$target" = latest ] && echo "$( date +%s )|$ver|" > $SU_CHK
	case "$( vcmp "$ver" "$cur" )" in
		eq) say "$cur is installed already"; result 0 "$cur" "$ver" same; return 0 ;;
		lt) [ "$target" = latest ] && { say "the latest release $ver is not newer than $cur"; result 0 "$cur" "$ver" same; return 0; } ;;
	esac
	if [ "$mode" = auto ] && [ "$( cat $SU_SKIP 2>/dev/null )" = "$REL_TAG" ]; then
		say "$ver was installed before and taken back: waiting for a newer release"
		result 0 "$cur" "$ver" skip
		return 0
	fi
	local files rollback= baseline= item
	fetch_set "$ver"
	rc=$?
	if [ $rc != 0 ]; then result $rc "$cur" "$ver" "get:$rc"; return $rc; fi
	files=$SU_FILES
	# Release filenames include the version. Keep both verified sets until
	# the transaction ends, even if the new version breaks name resolution.
	if rel_get "v$cur" && [ "$REL_TAG" = "v$cur" ] && fetch_set "$cur"; then
		rollback=$SU_FILES
		say "Verified local recovery packages for $cur"
	else
		if [ "$mode" = auto ]; then
			say "Cannot verify recovery packages for $cur. Postponing automatic update."
			result 31 "$cur" "$ver" "get:31"
			return 31
		fi
		say "No local recovery packages for $cur. Recovery will require network access."
	fi
	was=$( pidof nfqws2 )
	for item in route dnsmasq rpcd uhttpd dns; do
		check_link "$item" && baseline="$baseline $item"
	done
	install_set "$ver" "$files"
	if verify "$ver" "$was" && check_health; then
		if [ "$( vcmp "$ver" "$cur" )" = gt ]; then echo "v$cur" > $SU_PREV; rm -f $SU_SKIP; else echo "v$cur" > $SU_SKIP; rm -f $SU_PREV; fi
		say "installed $ver"
		zap_log "plugin update ($mode): $cur -> $ver installed"
		result 0 "$cur" "$ver" ok
		return 0
	fi
	if verify "$cur" "" >/dev/null; then
		say "ERROR: $ver was not installed, $cur stays"
		zap_log "plugin update ($mode): $ver was not installed, $cur stays"
		result 20 "$cur" "$ver" "$SU_REASON"
		return 20
	fi
	say "$ver does not work here: returning to $cur"
	echo "v$ver" > $SU_SKIP
	if [ -z "$rollback" ] && rel_get "v$cur" && fetch_set "$cur"; then rollback=$SU_FILES; fi
	if [ -n "$rollback" ]; then install_set "$cur" "$rollback"; fi
	if verify "$cur" "$was" && check_health; then
		rm -f $SU_PREV
		say "returned to $cur; $ver will not be installed by itself again"
		zap_log "plugin update ($mode): $ver failed its check after the install, returned to $cur"
		result 21 "$cur" "$ver" back
		return 21
	fi
	say "ERROR: could not return to $cur"
	zap_log "plugin update ($mode): $ver failed its check after the install and $cur could not be put back"
	result 22 "$cur" "$ver" stuck
	return 22
}

trim_log()
{
	[ -f $SU_LOG ] && [ "$( wc -c < $SU_LOG )" -gt 65536 ] && tail -n 200 $SU_LOG > $SU_LOG.tmp && mv -f $SU_LOG.tmp $SU_LOG
}

copy_self()
{
	rm -rf $SU_RUN
	mkdir $SU_RUN && cp -f "$EXE_DIR/selfupdate.sh" "$EXE_DIR/comfunc.sh" $SU_RUN/ && chmod 755 $SU_RUN/selfupdate.sh
}

su_cron()
{
	local m want= have
	m=$(( 0x$( { cat /sys/class/net/br-lan/address 2>/dev/null || cat /sys/class/net/eth0/address 2>/dev/null; } | md5sum | cut -c1-4 ) % 60 ))
	[ -f "$SU_ON" ] && want="$m 3 * * * $LUCI_DIR/selfupdate.sh auto >/dev/null 2>&1 # $SU_MARKER"
	have=$( grep "$SU_MARKER" $CRONTAB_FILE 2>/dev/null )
	[ "$have" = "$want" ] && return 0
	cron_task "$SU_MARKER" "$( [ -n "$want" ] && echo 1 || echo 0 )" "$m 3 * * *" "17 3 * * *" "$LUCI_DIR/selfupdate.sh" auto
}

do_status()
{
	local cur names p line
	names=$( inst_names )
	cur=$( cur_ver )
	echo "inst|$cur|$( echo $names | tr ' ' ',' )"
	[ -n "$SU_TEST" ] && echo "test|on|$SU_API"
	echo "auto|$( [ -f "$SU_ON" ] && echo on || echo off )|$( grep "$SU_MARKER" $CRONTAB_FILE 2>/dev/null | awk '{ printf "%02d:%02d", $2, $1 }' )"
	if p=$( job_pid ) || p=$( job_pid $SU_SPID ); then echo "job|run|$p"; else echo "job|idle"; fi
	[ -s $SU_CHK ] && echo "check|$( head -n 1 $SU_CHK )"
	[ -s $SU_RES ] && echo "last|$( head -n 1 $SU_RES )"
	line=$( cat $SU_PREV 2>/dev/null )
	tag_ok "$line" && [ "$line" != "v$cur" ] && echo "prev|${line#v}"
	line=$( cat $SU_SKIP 2>/dev/null )
	tag_ok "$line" && echo "skip|${line#v}"
	return 0
}

su_dir

case "$1" in
	status)
		do_status
		;;
	check)
		if rel_get latest; then
			echo "$( date +%s )|${REL_TAG#v}|" > $SU_CHK
		else
			echo "$( date +%s )||$REL_ERR" > $SU_CHK
		fi
		rm -rf $SU_WORK
		do_status
		;;
	start)
		t=${2:-latest}
		[ "$t" = latest ] || tag_ok "$t" || { echo "ERROR: usage: selfupdate.sh start [v<version>-r<N>]"; exit 2; }
		if job_pid >/dev/null || job_pid $SU_SPID >/dev/null; then echo "ERROR: another update is running"; exit 10; fi
		copy_self || { echo "ERROR: cannot copy the script to /tmp"; exit 1; }
		trim_log
		rm -f $SU_RES
		bg_run $SU_SPID "$SU_RUN/selfupdate.sh _run $t hand >> $SU_LOG 2>&1; rm -rf $SU_RUN $SU_SPID" || { echo "ERROR: cannot start"; exit 1; }
		echo "started"
		;;
	run)
		t=${2:-latest}
		[ "$t" = latest ] || tag_ok "$t" || { echo "ERROR: usage: selfupdate.sh run [v<version>-r<N>]"; exit 2; }
		copy_self || { echo "ERROR: cannot copy the script to /tmp"; exit 1; }
		trim_log
		rm -f $SU_RES
		$SU_RUN/selfupdate.sh _run "$t" hand 2>&1 | tee -a $SU_LOG
		rc=$( cut -d'|' -f1 $SU_RES 2>/dev/null )
		rm -rf $SU_RUN
		exit ${rc:-1}
		;;
	auto)
		if [ ! -f "$SU_ON" ]; then su_cron; exit 0; fi
		copy_self || exit 1
		trim_log
		$SU_RUN/selfupdate.sh _run latest auto >> $SU_LOG 2>&1
		rc=$?
		rm -rf $SU_RUN
		exit $rc
		;;
	_run)
		do_run "$2" "$3"
		exit $?
		;;
	on)
		mkdir -p "$SU_ETC" && : > "$SU_ON" || exit 1
		rm -f "$SU_ETC/selfupdate.off"
		su_cron
		do_status
		;;
	off)
		mkdir -p $SU_ETC
		rm -f "$SU_ON" "$SU_ETC/selfupdate.off"
		su_cron
		do_status
		;;
	cron)
		su_cron
		;;
	log)
		cat $SU_LOG 2>/dev/null
		;;
	*)
		echo "usage: selfupdate.sh status | check | start [tag] | run [tag] | auto | on | off | cron | log"
		exit 2
		;;
esac
exit 0
