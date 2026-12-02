#!/bin/sh

EXE_DIR=$(cd "$(dirname "$0")" 2>/dev/null || exit 1; pwd)

opt_check=
opt_prerelease=
opt_update=
opt_forced=
opt_rollback=
opt_newer=

while getopts "cu:pfrn" opt; do
	case $opt in
		c) opt_check=true;;
		p) opt_prerelease=true;;
		u) opt_update="$OPTARG";;
		f) opt_forced=true;;
		r) opt_rollback=true;;
		n) opt_newer=true;;
		*) echo "ERROR: usage: update-pkg.sh [-c] [-p] [-u <tag|release file>] [-f] [-n] [-r]"; exit 2;;
	esac
done

if [ -f "$EXE_DIR/comfunc.sh" ]; then
	. $EXE_DIR/comfunc.sh
else
	ZAPRET_CFG_NAME="zapret2"
	ZAPRET_BASE="/opt/zapret2"
	ZAPRET_INITD="/etc/init.d/zapret2"
	zap_log() { :; }
	get_distrib_param() { sed -n "s/^$1='\?\([^']*\)'\?\$/\1/p" /etc/openwrt_release 2>/dev/null; }
fi

. /usr/share/libubox/jshn.sh

GH_REPO=bol-van/zapret2
GH_API="https://api.github.com/repos/$GH_REPO"
GH_RAW="https://raw.githubusercontent.com/$GH_REPO"
BACKUP_FILE="$ZAPRET_BASE.prev.tar.gz"
[ -f /etc/zapret2-luci/update.test ] && . /etc/zapret2-luci/update.test
VERSION_FILE="$ZAPRET_BASE/.zapret2-version"
WORK_DIR=/tmp/$ZAPRET_CFG_NAME.d/upd

CURL_TIMEOUT=15
CURL_UA="luci-app-zapret2"

REL_TAG=
REL_VER=
REL_URL=
REL_SHA_URL=
ZAP_PKG_URL=

curl_get()
{
	local url="$1"
	local out="$2"
	local hdr="$WORK_DIR/hdr"
	local status
	mkdir -p "$WORK_DIR"
	rm -f "$hdr" "$out" 2>/dev/null
	curl -sL -D "$hdr" -o "$out" --max-time "$CURL_TIMEOUT" \
	     -A "$CURL_UA" -H "Accept: application/vnd.github+json" \
	     -H "Cache-Control: no-cache" "$url" 2>/dev/null
	status=$( grep -i '^HTTP/' "$hdr" 2>/dev/null | tail -n 1 | awk '{print $2}' | tr -d '\r' )
	rm -f "$hdr"
	[ "$status" = 200 ] && return 0
	echo "ERROR: cannot download \"$url\" (status = $status)"
	return 1
}

parse_release_obj()
{
	local names name url draft pre aid
	json_get_var draft draft
	json_get_var pre prerelease
	json_get_var REL_TAG tag_name
	[ "$draft" = "1" ] && return 1
	[ "$opt_prerelease" != "true" ] && [ "$pre" = "1" ] && return 1
	REL_URL=
	REL_SHA_URL=
	json_select assets >/dev/null 2>&1 || return 1
	json_get_keys names
	for aid in $names; do
		json_select "$aid" >/dev/null 2>&1 || continue
		json_get_var name name
		json_get_var url browser_download_url
		case "$name" in
			*openwrt-embedded.tar.gz) REL_URL="$url" ;;
			sha256sum.txt)            REL_SHA_URL="$url" ;;
		esac
		json_select ..
	done
	json_select ..
	[ -n "$REL_URL" ] && return 0
	return 1
}

get_release_by_tag()
{
	local tag="$1"
	local body="$WORK_DIR/release.json"
	local txt
	REL_TAG=; REL_URL=; REL_SHA_URL=
	echo "Look up release $tag..."
	curl_get "$GH_API/releases/tags/$tag" "$body" || return 103
	txt=$( cat "$body" )
	rm -f "$body"
	json_load "$txt" || { echo "ERROR: cannot parse GitHub answer"; json_cleanup; return 151; }
	opt_prerelease=true
	if parse_release_obj; then
		json_cleanup
		return 0
	fi
	json_cleanup
	echo "ERROR: release $tag has no openwrt-embedded tarball!"
	return 150
}

get_latest_release()
{
	local body="$WORK_DIR/releases.json"
	local txt keys rid
	REL_TAG=; REL_URL=; REL_SHA_URL=

	if [ "$opt_prerelease" = "true" ]; then
		echo "Download releases info (including prereleases)..."
		curl_get "$GH_API/releases?per_page=10" "$body" || return 103
	else
		echo "Download releases info..."
		curl_get "$GH_API/releases/latest" "$body" || return 103
	fi
	[ -s "$body" ] || { echo "ERROR: empty answer from GitHub API"; return 104; }
	txt=$( cat "$body" )
	rm -f "$body"

	if [ "$opt_prerelease" = "true" ]; then
		json_load "{\"rel\":$txt}" || { echo "ERROR: cannot parse GitHub answer"; json_cleanup; return 151; }
		json_select rel || { json_cleanup; return 151; }
		json_get_keys keys
		for rid in $keys; do
			json_select "$rid" || continue
			if parse_release_obj; then
				json_cleanup
				return 0
			fi
			json_select ..
		done
		json_cleanup
		echo "ERROR: no release with an openwrt-embedded tarball found!"
		return 150
	fi

	json_load "$txt" || { echo "ERROR: cannot parse GitHub answer"; json_cleanup; return 151; }
	if parse_release_obj; then
		json_cleanup
		return 0
	fi
	json_cleanup
	echo "ERROR: latest release has no openwrt-embedded tarball!"
	return 150
}

tag_to_version()
{
	local t="$1"
	echo "${t#v}"
}

installed_version()
{
	local ver
	if [ -f "$VERSION_FILE" ]; then
		ver=$( head -n 1 "$VERSION_FILE" | tr -d ' \r\n' )
		[ -n "$ver" ] && { echo -n "$ver"; return 0; }
	fi
	if command -v opkg >/dev/null 2>&1; then
		ver=$( opkg list-installed "$ZAPRET_CFG_NAME" 2>/dev/null | awk -F' - ' '{print $2}' | tr -d '\r' )
		[ -n "$ver" ] && { echo -n "$ver"; return 0; }
	fi
	if command -v apk >/dev/null 2>&1; then
		ver=$( apk info -s "$ZAPRET_CFG_NAME" 2>/dev/null | head -n 1 | awk '{print $1}' )
		[ -n "$ver" ] && { echo -n "${ver##*-}"; return 0; }
	fi
	echo ""
	return 1
}

normalize_version()
{
	local ver="$1"
	local base rel old_ifs
	case "$ver" in
		*-r[0-9]*) rel="${ver##*-r}"; base="${ver%-r*}" ;;
		*)         rel=1; base="$ver" ;;
	esac
	old_ifs="$IFS" ; IFS='.' ; set -- $base ; IFS="$old_ifs"
	echo "${1:-0}.${2:-0}.${3:-0}.${4:-0}.${rel:-1}"
}

pkg_version_cmp()
{
	local ver1=$( normalize_version "$1" )
	local ver2=$( normalize_version "$2" )
	local x1 x2 fld
	for fld in 1 2 3 4 5; do
		x1=$( echo "$ver1" | cut -d. -f$fld )
		x2=$( echo "$ver2" | cut -d. -f$fld )
		case "$x1$x2" in
			*[!0-9]*) [ "$x1" != "$x2" ] && { echo -n "L"; return 0; } ;;
			*)
				[ "$x1" -gt "$x2" ] && { echo -n "G"; return 0; }
				[ "$x1" -lt "$x2" ] && { echo -n "L"; return 0; }
				;;
		esac
	done
	echo -n "E"
}

arch_candidates()
{
	case "$1" in
		aarch64*)    echo "linux-arm64 linux-arm" ;;
		arm*)        echo "linux-arm" ;;
		mips64el*)   echo "linux-mipsel linux-mips64" ;;
		mips64*)     echo "linux-mips64 linux-mips" ;;
		mipsel*)     echo "linux-mipsel linux-mips" ;;
		mips*)       echo "linux-mips linux-lexra linux-mipsel" ;;
		x86_64*)     echo "linux-x86_64 linux-x86" ;;
		i386*|x86*)  echo "linux-x86 linux-x86_64" ;;
		powerpc*)    echo "linux-ppc" ;;
		riscv64*)    echo "linux-riscv64" ;;
		*)           echo "linux-x86_64 linux-arm64 linux-arm linux-mipsel linux-mips linux-mips64 linux-x86 linux-ppc linux-riscv64 linux-lexra" ;;
	esac
}

elf_arch_matches()
{
	local a="$1"
	local b="$2"
	local t="$WORK_DIR/elfcmp"
	[ -f "$a" ] && [ -f "$b" ] || return 1
	dd if="$a" bs=1 skip=4 count=1 of="$t.a1" 2>/dev/null
	dd if="$b" bs=1 skip=4 count=1 of="$t.b1" 2>/dev/null
	cmp -s "$t.a1" "$t.b1" || return 1
	dd if="$a" bs=1 skip=18 count=2 of="$t.a2" 2>/dev/null
	dd if="$b" bs=1 skip=18 count=2 of="$t.b2" 2>/dev/null
	cmp -s "$t.a2" "$t.b2"
}

check_bin_dir()
{
	local dir="$1"
	local exe="$dir/ip2net"
	local out
	[ -f "$exe" ] || return 1
	chmod 755 "$dir"/* 2>/dev/null
	if [ -n "$SH_REF" ]; then
		elf_arch_matches "$exe" "$SH_REF" || return 1
	fi
	out=$( echo 0.0.0.0 | "$exe" 2>/dev/null )
	[ -n "$out" ]
}

apply_daemon_log_patch()
{
	local initf="$ZAPRET_BASE/init.d/openwrt/zapret2"
	local tmp="$initf.dlp"
	[ -f "$initf" ] || return 1
	grep -q 'DAEMON_LOG_FILE' "$initf" && return 0   # already there
	grep -q 'procd_set_param command \$2 \$3' "$initf" || return 1

	awk '
		/^[[:blank:]]*echo "Starting daemon \$1: \$2 \$3"/ {
			print
			print "\tlocal DAEMON_NAME=\"$DAEMONBASE\""
			print "\tlocal DAEMON_IDNUM=$1"
			print "\tlocal DAEMON_PATH=\"$2\""
			print "\tlocal DAEMON_ARGS=\"$3\""
			print "\tlocal DAEMON_CFG=\"${DAEMON_CFGNAME:-main}\""
			print "\tlocal DAEMON_LOG="
			print "\tif [ -n \"$DAEMON_LOG_FILE\" ]; then"
			print "\t\tDAEMON_LOG=$( echo \"$DAEMON_LOG_FILE\" | sed \"s|<DAEMON_NAME>|$DAEMON_NAME|g; s|<DAEMON_IDNUM>|$DAEMON_IDNUM|g; s|<DAEMON_CFGNAME>|$DAEMON_CFG|g\" )"
			print "\t\t[ -f \"$DAEMON_LOG\" ] && rm -f \"$DAEMON_LOG\""
			print "\t\tif [ \"$DAEMON_LOG_ENABLE\" = \"1\" ]; then"
			print "\t\t\tDAEMON_ARGS=\"--debug=@$DAEMON_LOG $DAEMON_ARGS\""
			print "\t\tfi"
			print "\tfi"
			next
		}
		/^[[:blank:]]*procd_set_param command \$2 \$3/ {
			print "\tprocd_set_param command $DAEMON_PATH $DAEMON_ARGS"
			next
		}
		{ print }
	' "$initf" > "$tmp" || { rm -f "$tmp"; return 1; }

	if grep -q 'DAEMON_LOG_FILE' "$tmp" && grep -q 'command \$DAEMON_PATH' "$tmp"; then
		cat "$tmp" > "$initf"
		rm -f "$tmp"
		chmod 755 "$initf"
		return 0
	fi
	rm -f "$tmp"
	return 1
}

print_changelog()
{
	local tag="$1" from="$2" f="$WORK_DIR/changes.txt" line v show=0 any=0
	[ -n "$tag" ] || return 1
	curl_get "$GH_RAW/$tag/docs/changes.txt" "$f" >/dev/null 2>&1 || return 1
	[ -s "$f" ] || return 1
	if [ -n "$from" ]; then
		echo "=========== changes since $from ==========="
	else
		echo "=========== changes in $tag ==========="
	fi
	while IFS= read -r line; do
		line=$( printf '%s' "$line" | tr -d '\r' )
		if echo "$line" | grep -qE '^v?[0-9]+(\.[0-9]+)+[[:blank:]]*$'; then
			v=$( echo "$line" | tr -d ' v' )
			show=1
			if [ -n "$from" ]; then
				[ "$( pkg_version_cmp "$from" "$v" )" != "L" ] && show=0
			else
				[ "$( pkg_version_cmp "${tag#v}" "$v" )" != "E" ] && show=0
			fi
		fi
		[ $show = 1 ] && { echo "$line"; any=1; }
	done < "$f"
	[ $any = 0 ] && echo "(no entries newer than the installed version)"
	echo "============================================================="
	rm -f "$f"
	return 0
}

backup_version()
{
	[ -s "$BACKUP_FILE" ] || return 1
	tar xzf "$BACKUP_FILE" -O "$( basename "$ZAPRET_BASE" )/.zapret2-version" 2>/dev/null | head -n 1 | tr -d ' \r\n'
}

make_backup()
{
	local parent name size free excl="$WORK_DIR/backup.excl" tmp="$BACKUP_FILE.new"
	[ -x "$ZAPRET_BASE/nfq2/nfqws2" ] || return 1
	parent=$( dirname "$ZAPRET_BASE" )
	name=$( basename "$ZAPRET_BASE" )
	printf '%s\n' "$name/config" "$name/config.new" "$name/ipset" "$name/ipset/*" \
		"$name/init.d/openwrt/custom.d" "$name/init.d/openwrt/custom.d/*" > "$excl"
	( cd "$parent" && tar czf "$tmp" -X "$excl" "$name" ) 2>/dev/null
	if [ $? -ne 0 ] || [ ! -s "$tmp" ]; then
		rm -f "$tmp"
		echo "NOTE: could not create a backup of the installed version"
		return 1
	fi
	size=$( wc -c < "$tmp" )
	free=$( df -k "$parent" 2>/dev/null | awk 'NR==2 {print $4}' )
	if [ -n "$free" ] && [ $(( free * 1024 )) -lt $(( size * 3 )) ]; then
		rm -f "$tmp"
		echo "NOTE: not enough free space for a backup ($size bytes needed), skipped"
		return 1
	fi
	mv -f "$tmp" "$BACKUP_FILE"
	echo "Backup of version $( installed_version ) saved to $BACKUP_FILE ($size bytes)"
	return 0
}

ensure_init_script()
{
	local created=0
	if [ ! -e "$ZAPRET_INITD" ] && [ ! -L "$ZAPRET_INITD" ] && [ -f "$ZAPRET_BASE/init.d/openwrt/zapret2" ]; then
		ln -fs "$ZAPRET_BASE/init.d/openwrt/zapret2" "$ZAPRET_INITD" && created=1
		echo "Created $ZAPRET_INITD -> $ZAPRET_BASE/init.d/openwrt/zapret2"
	fi
	if [ -d /etc/hotplug.d/iface ] && ! ls /etc/hotplug.d/iface/??-zapret2 >/dev/null 2>&1 &&
	   [ -f "$ZAPRET_BASE/init.d/openwrt/90-zapret2" ]; then
		ln -fs "$ZAPRET_BASE/init.d/openwrt/90-zapret2" /etc/hotplug.d/iface/90-zapret2 &&
			echo "Linked the interface hotplug hook /etc/hotplug.d/iface/90-zapret2"
	fi
	if [ $created = 1 ]; then
		"$ZAPRET_INITD" enable >/dev/null 2>&1 && echo "Service autostart enabled"
		if ! command -v fw4 >/dev/null 2>&1 && command -v fw3 >/dev/null 2>&1; then
			echo "NOTE: iptables/fw3 firewall detected: run $ZAPRET_BASE/install_easy.sh once for the firewall include"
		fi
		rm -f /tmp/luci-indexcache* 2>/dev/null
		rm -rf /tmp/luci-modulecache 2>/dev/null
	fi
}

do_rollback()
{
	local bver name gzf plain was_running=0
	if [ ! -s "$BACKUP_FILE" ]; then
		echo "ERROR: no backup found ($BACKUP_FILE)"
		return 240
	fi
	bver=$( backup_version )
	echo "Roll back from $( installed_version ) to ${bver:-<unknown>}"
	if [ -x "$ZAPRET_INITD" ] && "$ZAPRET_INITD" running >/dev/null 2>&1; then
		was_running=1
		echo "Stop the service..."
		"$ZAPRET_INITD" stop >/dev/null 2>&1
	fi
	tar tzf "$BACKUP_FILE" 2>/dev/null | grep '\.gz$' | while read -r gzf; do
		plain="$( dirname "$ZAPRET_BASE" )/${gzf%.gz}"
		[ -f "$plain" ] && rm -f "$plain"
	done
	( cd "$( dirname "$ZAPRET_BASE" )" && tar xzf "$BACKUP_FILE" ) || {
		echo "ERROR: cannot extract the backup"
		return 241
	}
	rm -f "$BACKUP_FILE"
	apply_daemon_log_patch >/dev/null 2>&1
	[ -x "$EXE_DIR/renew-cfg.sh" ] && "$EXE_DIR/renew-cfg.sh" >/dev/null 2>&1
	[ -x "$EXE_DIR/sync_config.sh" ] && "$EXE_DIR/sync_config.sh" >/dev/null 2>&1
	if [ $was_running = 1 ]; then
		echo "Start the service..."
		"$ZAPRET_INITD" start >/dev/null 2>&1
	fi
	rm -f /tmp/zapret2.d/latest.txt
	zap_log "rolled back zapret2 to ${bver:-<unknown>}"
	echo "RESULT: (R) zapret2 rolled back to ${bver:-<unknown>}"
	return 0
}

if [ "$opt_rollback" = "true" ]; then
	mkdir -p "$WORK_DIR"
	do_rollback
	rc=$?
	rm -rf "$WORK_DIR"
	exit $rc
fi

if [ "$opt_check" != "true" ] && [ -z "$opt_update" ]; then
	echo 'ERROR: Incorrect arguments'
	exit 4
fi

opt_tag=
case "$opt_update" in
	'')                 ;;                  # check mode
	@)                  opt_check="true" ;; # install the latest release
	http://*|https://*) opt_check= ;;       # install a given tarball url
	/*)                 opt_check= ;;       # install a tarball on the router
	*)                  opt_tag="$opt_update"; opt_check= ;;  # install a given tag
esac

ZAP_CPU_ARCH=$( get_distrib_param DISTRIB_ARCH 2>/dev/null )
[ -z "$ZAP_CPU_ARCH" ] && ZAP_CPU_ARCH="unknown"
echo "DISTRIB_ARCH: $ZAP_CPU_ARCH"
echo "Release feed: https://github.com/$GH_REPO/releases"

if ! command -v curl >/dev/null 2>&1; then
	echo "ERROR: Required package \"curl\" not installed!"
	exit 10
fi
if ! curl -V | grep -q 'https'; then
	echo "ERROR: package \"curl\" not supported HTTPS protocol!"
	echo "NOTE: Please install package \"curl-ssl\""
	exit 11
fi

mkdir -p "$WORK_DIR"

if [ -n "$opt_tag" ]; then
	get_release_by_tag "$opt_tag"
	rc=$?
	if [ $rc -ne 0 ]; then
		echo "ERROR: get_release_by_tag returned error code: $rc"
		exit $rc
	fi
	REL_VER=$( tag_to_version "$REL_TAG" )
	echo "Requested release tag: $REL_TAG"
	echo "Requested release url: $REL_URL"
elif [ "$opt_check" = "true" ]; then
	get_latest_release
	rc=$?
	if [ $rc -ne 0 ]; then
		echo "ERROR: get_latest_release returned error code: $rc"
		exit $rc
	fi
	REL_VER=$( tag_to_version "$REL_TAG" )
	echo "Latest release tag: $REL_TAG"
	echo "Latest release url: $REL_URL"
fi

ZAP_CUR_VER=$( installed_version )
echo "Current installed version: ${ZAP_CUR_VER:-<unknown>}"

case "$opt_update" in
	http://*|https://*|/*)
		ZAP_PKG_URL="$opt_update"
		REL_VER=$( echo "${ZAP_PKG_URL##*/}" | sed 's/^zapret2-v//; s/-openwrt-embedded\.tar\.gz$//' )
		;;
	*)
		ZAP_PKG_URL="$REL_URL"
		;;
esac

if [ -z "$ZAP_PKG_URL" ]; then
	echo "ERROR: release tarball not found!"
	exit 199
fi

echo "Target version: $REL_VER"
echo "ZAP_PKG_URL = $ZAP_PKG_URL"

ZAP_VER_CMP=$( pkg_version_cmp "$ZAP_CUR_VER" "$REL_VER" )

if [ -z "$opt_update" ]; then
	bver=$( backup_version )
	[ -n "$bver" ] && echo "BACKUP: $bver"
	[ "$ZAP_VER_CMP" = "L" ] && print_changelog "$REL_TAG" "$ZAP_CUR_VER"
	case "$ZAP_VER_CMP" in
		E) echo "RESULT: (E) No update required for this package!" ;;
		G) echo "RESULT: (G) You have a newer version installed than the one on GitHub!" ;;
		L) echo "RESULT: (L) You have an older version installed than the one on GitHub!" ;;
		*) echo "ERROR: REL_VER='$REL_VER' ZAP_VER_CMP='$ZAP_VER_CMP'"; exit 199 ;;
	esac
	exit 0
fi

if [ "$opt_newer" = "true" ] && [ "$ZAP_VER_CMP" = "G" ]; then
	echo "RESULT: (G) The installed version is newer: left as it is"
	exit 0
fi

if [ "$opt_forced" != "true" ] && [ "$ZAP_VER_CMP" = "E" ]; then
	echo "RESULT: (E) No update required for this package!"
	exit 0
fi

rm -rf "$WORK_DIR"
mkdir -p "$WORK_DIR" || { echo "ERROR: cannot create $WORK_DIR"; exit 205; }

case "$ZAP_PKG_URL" in
	/*)
		TARBALL="$ZAP_PKG_URL"
		if [ ! -s "$TARBALL" ]; then
			echo "ERROR: $TARBALL not found"
			rm -rf "$WORK_DIR"
			exit 215
		fi
		echo "Local tarball: $( wc -c < "$TARBALL" ) bytes"
		;;
	*)
		TARBALL="$WORK_DIR/${ZAP_PKG_URL##*/}"
		echo "Download tarball..."
		curl -sL --retry 3 --retry-delay 1 --max-time 300 -A "$CURL_UA" \
		     "$ZAP_PKG_URL" -o "$TARBALL"
		if [ $? -ne 0 ] || [ ! -s "$TARBALL" ]; then
			echo "ERROR: cannot download $ZAP_PKG_URL"
			rm -rf "$WORK_DIR"
			exit 215
		fi
		echo "Downloaded $( wc -c < "$TARBALL" ) bytes"
		;;
esac

SHA_FILE=
if [ -n "$REL_SHA_URL" ] && command -v sha256sum >/dev/null 2>&1; then
	if curl_get "$REL_SHA_URL" "$WORK_DIR/sha256sum.txt"; then
		SHA_FILE="$WORK_DIR/sha256sum.txt"
	fi
fi
case "$ZAP_PKG_URL" in
	/*) [ -s "${ZAP_PKG_URL%/*}/sha256sum.txt" ] && command -v sha256sum >/dev/null 2>&1 && SHA_FILE="${ZAP_PKG_URL%/*}/sha256sum.txt" ;;
esac
if [ -z "$SHA_FILE" ]; then
	case "$ZAP_PKG_URL" in
		/*) echo "NOTE: checksums unavailable, binaries will not be verified" ;;
		*) echo "ERROR: the release has no sha256sum.txt: nothing is installed without checksums"; rm -rf "$WORK_DIR"; exit 218 ;;
	esac
fi

TOP=$( tar tzf "$TARBALL" 2>/dev/null | head -n 1 | cut -d/ -f1 )
if [ -z "$TOP" ]; then
	echo "ERROR: cannot read the tarball"
	rm -rf "$WORK_DIR"
	exit 220
fi
echo "Archive root: $TOP"

SRC="$WORK_DIR/$TOP"
echo "Extract (without binaries)..."
printf '%s\n' "$TOP/binaries/*" > "$WORK_DIR/exclude.pat"
tar xzf "$TARBALL" -C "$WORK_DIR" -X "$WORK_DIR/exclude.pat" || {
	echo "ERROR: cannot extract the tarball"
	rm -rf "$WORK_DIR"
	exit 221
}

SH_REF=
for f in /bin/busybox /bin/sh /usr/bin/curl; do
	[ -x "$f" ] && { SH_REF="$f"; break; }
done

BIN_ARCH=
for cand in $( arch_candidates "$ZAP_CPU_ARCH" ); do
	rm -rf "$SRC/binaries"
	tar xzf "$TARBALL" -C "$WORK_DIR" "$TOP/binaries/$cand" 2>/dev/null || continue
	if check_bin_dir "$SRC/binaries/$cand"; then
		BIN_ARCH="$cand"
		break
	fi
	echo "NOTE: $cand does not run on this machine, trying the next one"
done

if [ -z "$BIN_ARCH" ]; then
	echo "ERROR: no usable binaries found for arch \"$ZAP_CPU_ARCH\""
	rm -rf "$WORK_DIR"
	exit 225
fi
echo "Binaries: $BIN_ARCH"

if [ -n "$SHA_FILE" ]; then
	echo "Verify binaries..."
	for exe in nfqws2 mdig ip2net; do
		f="$SRC/binaries/$BIN_ARCH/$exe"
		[ -f "$f" ] || continue
		want=$( grep "[[:space:]]\*\?$TOP/binaries/$BIN_ARCH/$exe\$" "$SHA_FILE" | head -n 1 | awk '{print $1}' )
		if [ -z "$want" ]; then
			echo "ERROR: no checksum entry for $exe"
			rm -rf "$WORK_DIR"
			exit 217
		fi
		have=$( sha256sum "$f" | awk '{print $1}' )
		if [ "$want" != "$have" ]; then
			echo "ERROR: checksum mismatch for $exe!"
			echo "  expected: $want"
			echo "  got     : $have"
			rm -rf "$WORK_DIR"
			exit 217
		fi
		echo "  $exe: OK"
	done
fi

SVC_WAS_RUNNING=0
if [ -x "$ZAPRET_INITD" ]; then
	"$ZAPRET_INITD" running >/dev/null 2>&1 && SVC_WAS_RUNNING=1
	if [ "$SVC_WAS_RUNNING" = "1" ]; then
		echo "Stop the service..."
		"$ZAPRET_INITD" stop >/dev/null 2>&1
	fi
fi

BACKUP_MADE=0
make_backup && BACKUP_MADE=1

echo "Install files into $ZAPRET_BASE..."
mkdir -p "$ZAPRET_BASE"
rm -rf "$SRC/binaries"
cp -a "$SRC/." "$ZAPRET_BASE/" || {
	echo "ERROR: cannot copy files into $ZAPRET_BASE"
	rm -rf "$WORK_DIR"
	exit 230
}

find "$SRC" -type f -name '*.gz' | while read -r gzf; do
	rel=${gzf#$SRC/}
	plain="$ZAPRET_BASE/${rel%.gz}"
	if [ -f "$plain" ]; then
		rm -f "$plain"
		echo "  dropped stale ${rel%.gz}"
	fi
done

echo "Install binaries..."
tar xzf "$TARBALL" -C "$WORK_DIR" "$TOP/binaries/$BIN_ARCH" 2>/dev/null
for pair in "nfqws2:nfq2" "mdig:mdig" "ip2net:ip2net"; do
	exe=${pair%%:*}
	sub=${pair##*:}
	if [ -f "$SRC/binaries/$BIN_ARCH/$exe" ]; then
		mkdir -p "$ZAPRET_BASE/$sub"
		cp -f "$SRC/binaries/$BIN_ARCH/$exe" "$ZAPRET_BASE/$sub/$exe"
		chmod 755 "$ZAPRET_BASE/$sub/$exe"
		echo "  $sub/$exe"
	else
		echo "WARNING: $exe missing in binaries/$BIN_ARCH"
	fi
done

chmod 755 "$ZAPRET_BASE"/*.sh 2>/dev/null
chmod 755 "$ZAPRET_BASE"/ipset/*.sh 2>/dev/null
chmod 755 "$ZAPRET_BASE"/init.d/openwrt/zapret2 2>/dev/null

if apply_daemon_log_patch; then
	echo "Per-daemon log support: present"
else
	echo "WARNING: could not add per-daemon log support to the init script;"
	echo "         DAEMON_LOG_ENABLE and the Log Viewer page will stay empty"
	zap_log "update: daemon log patch could not be applied"
fi

echo "$REL_VER" > "$VERSION_FILE"
rm -f /tmp/zapret2.d/latest.txt

ensure_init_script

if [ -x "$EXE_DIR/renew-cfg.sh" ]; then
	"$EXE_DIR/renew-cfg.sh" >/dev/null 2>&1
fi
if [ -x "$EXE_DIR/sync_config.sh" ]; then
	"$EXE_DIR/sync_config.sh" >/dev/null 2>&1
fi

if [ -s "$ZAPRET_CONFIG" ] && [ -x "$EXE_DIR/check-opt.sh" ] &&
   ! ${ZAPRET2_UPD_CHECK:-"$EXE_DIR/check-opt.sh"} > "$WORK_DIR/check.log" 2>&1; then
	echo "ERROR: nfqws2 $REL_VER refuses the settings in use:"
	grep -iE 'error|not exist|invalid|FAIL' "$WORK_DIR/check.log" | head -n 5 | sed 's/^/  /'
	if [ "$BACKUP_MADE" = 1 ]; then
		echo "Putting the previous version back..."
		do_rollback > "$WORK_DIR/rollback.log" 2>&1
		rc=$?
		grep -v '^RESULT:' "$WORK_DIR/rollback.log"
		rm -rf "$WORK_DIR"
		if [ "$SVC_WAS_RUNNING" = "1" ] && [ -x "$ZAPRET_INITD" ]; then
			echo "Start the service..."
			"$ZAPRET_INITD" start >/dev/null 2>&1
		fi
		[ $rc = 0 ] && echo "RESULT: (X) zapret2 $REL_VER was NOT installed: it refuses the settings in use. Change them (strategy editor: Check) and update again."
		zap_log "update to $REL_VER undone: nfqws2 refuses the settings in use"
		exit 218
	fi
	echo "WARNING: no backup of the previous version to go back to: zapret2 will not start until the settings are corrected (strategy editor: Check)"
fi

rm -rf "$WORK_DIR"

if [ "$SVC_WAS_RUNNING" = "1" ] && [ -x "$ZAPRET_INITD" ]; then
	echo "Start the service..."
	"$ZAPRET_INITD" start >/dev/null 2>&1
fi

zap_log "updated zapret2 to $REL_VER"
echo "RESULT: (+) zapret2 $REL_VER successfully installed!"
exit 0
