#!/bin/sh

EXE_DIR=$(cd "$(dirname "$0")" 2>/dev/null || exit 1; pwd)
[ -f "$EXE_DIR/comfunc.sh" ] || { echo "ERROR: file $EXE_DIR/comfunc.sh not found!"; exit 1; }
. $EXE_DIR/comfunc.sh

OUT="${HOSTLIST_EXT_OUT:-$ZAPRET_BASE/ipset/zapret-hosts-ext.txt}"
CACHE="${HOSTLIST_EXT_CACHE:-$ZAPRET_BASE/ipset/.ext-sources}"
WORK=/tmp/zapret2.d/hostlist-ext.$$
LOCK=/tmp/zapret2.d/hostlist-ext.lock
STATE=/tmp/zapret2.d/hostlist-ext.state
MAX_BYTES=33554432      # 32 MB per source
CURL_TIMEOUT=60

valid_url()
{
	echo "$1" | grep -qE '^https?://[A-Za-z0-9.-]+(:[0-9]+)?(/[A-Za-z0-9._~%/?=&+,;:@!*()-]*)?$'
}

normalize()
{
	tr -d '\r' | tr 'A-Z' 'a-z' | awk '
		function emit(d,   ex) {
			ex = ""
			if (substr(d, 1, 1) == "^") { ex = "^"; d = substr(d, 2) }
			sub(/^\*\./, "", d); sub(/^\./, "", d); sub(/\.$/, "", d)
			if (d == "" || length(d) > 253) { bad++; return }
			if (d ~ /^[0-9.]+$/ || d ~ /:/ || d ~ /\//) { bad++; return }   # IPv4, IPv6, CIDR
			if (d !~ /^[a-z0-9_]([a-z0-9_-]*[a-z0-9_])?(\.[a-z0-9_]([a-z0-9_-]*[a-z0-9_])?)+$/) { bad++; return }
			print ex d
		}
		{
			line = $0
			sub(/[[:blank:]]+#.*$/, "", line)
			sub(/^[[:blank:]]+/, "", line); sub(/[[:blank:]]+$/, "", line)
			if (line == "" || line ~ /^[#!;\[]/) next
			if (line ~ /^@@/) { bad++; next }                               # adblock allow rule
			if (line ~ /^\|\|/) {                                           # ||domain^$options
				sub(/^\|\|/, "", line); sub(/[\^$\/].*$/, "", line)
				emit(line); next
			}
			if (line ~ /^[a-z][a-z0-9+.-]*:\/\//) {                         # URL
				sub(/^[a-z][a-z0-9+.-]*:\/\//, "", line); sub(/[\/?#].*$/, "", line)
				sub(/^[^@]*@/, "", line); sub(/:[0-9]+$/, "", line)
				emit(line); next
			}
			n = split(line, w, /[[:blank:],]+/)
			if (n >= 2 && (w[1] ~ /^[0-9.]+$/ || w[1] ~ /:/)) {             # hosts file
				for (i = 2; i <= n; i++) if (w[i] != "localhost") emit(w[i])
				next
			}
			for (i = 1; i <= n; i++) emit(w[i])                              # one or a comma list
		}
		END { print bad + 0 > "/dev/stderr" }
	'
}

collapse()
{
	awk -F. '{ r = ""; for (i = NF; i >= 1; i--) r = r (r == "" ? "" : ".") $i; print r }' |
		sort -u | awk '
			{
				if (keep != "" && index($0, keep ".") == 1) next
				print; keep = $0
			}' |
		awk -F. '{ r = ""; for (i = NF; i >= 1; i--) r = r (r == "" ? "" : ".") $i; print r }' | sort
}

src_id() { echo "$1" | md5sum | cut -c1-12; }

do_update()
{
	local urls u id raw norm cnt bad total=0 failed=0 ok=0 status
	urls=$( uci -q get $ZAPRET_CFG_SEC.HOSTLIST_EXT_URL )
	mkdir -p "$WORK" "$CACHE" "$(dirname "$OUT")" || return 1
	: > "$WORK/state"
	echo "### $(date '+%Y-%m-%d %H:%M:%S') external host lists"
	for u in $urls; do
		total=$((total + 1))
		id=$( src_id "$u" )
		if ! valid_url "$u"; then
			echo "SKIP  $u: not an http(s) URL"
			echo "SRC=$id|bad url|0|$u" >> "$WORK/state"
			failed=$((failed + 1))
			continue
		fi
		raw="$WORK/$id.raw"
		code=$( curl -sL --max-time $CURL_TIMEOUT --max-filesize $MAX_BYTES -A "luci-app-zapret2" \
			-o "$raw" -w '%{http_code}' "$u" 2>/dev/null )
		rc=$?
		status=
		if [ $rc != 0 ] || [ "$code" != 200 ]; then
			status="download failed (curl $rc, HTTP $code)"
		else
			if gunzip -t "$raw" 2>/dev/null; then
				gunzip -c "$raw" > "$raw.u" 2>/dev/null && mv -f "$raw.u" "$raw"
			fi
			if head -c 2048 "$raw" | grep -qiE '<(!doctype|html|head|body)'; then
				status="an HTML page, not a list"
			fi
		fi
		if [ -z "$status" ]; then
			normalize < "$raw" 2> "$WORK/$id.bad" | sort -u > "$WORK/$id.norm"
			cnt=$( wc -l < "$WORK/$id.norm" ); bad=$( cat "$WORK/$id.bad" )
			if [ "$cnt" = 0 ]; then
				status="no valid entries"
			else
				cmp -s "$WORK/$id.norm" "$CACHE/$id.txt" || cp -f "$WORK/$id.norm" "$CACHE/$id.txt"
				echo "OK    $u: $cnt domains, $bad lines skipped"
				echo "SRC=$id|ok|$cnt|$u" >> "$WORK/state"
				ok=$((ok + 1))
				continue
			fi
		fi
		failed=$((failed + 1))
		if [ -s "$CACHE/$id.txt" ]; then
			echo "FAIL  $u: $status - the previous $( wc -l < "$CACHE/$id.txt" ) domains are kept"
			echo "SRC=$id|kept: $status|$( wc -l < "$CACHE/$id.txt" )|$u" >> "$WORK/state"
		else
			echo "FAIL  $u: $status"
			echo "SRC=$id|$status|0|$u" >> "$WORK/state"
		fi
	done

	: > "$WORK/merged"
	for u in $urls; do
		id=$( src_id "$u" )
		[ -s "$CACHE/$id.txt" ] && cat "$CACHE/$id.txt" >> "$WORK/merged"
		echo "$id" >> "$WORK/ids"
	done
	for f in "$CACHE"/*.txt; do
		[ -f "$f" ] || continue
		grep -qx "$( basename "$f" .txt )" "$WORK/ids" 2>/dev/null || rm -f "$f"
	done
	collapse < "$WORK/merged" > "$WORK/out"
	cnt=$( wc -l < "$WORK/out" )

	if [ "$total" = 0 ]; then
		echo "no URL configured"
		if uci -q get $ZAPRET_CFG_SEC.NFQWS2_OPT | grep -qF -- "${OUT##*/}"; then
			echo "NOTE: a profile of NFQWS2_OPT names ${OUT##*/}: the file is kept"
		else
			rm -f "$OUT"
		fi
	elif [ "$cnt" = 0 ]; then
		if [ -s "$OUT" ]; then
			cnt=$( wc -l < "$OUT" )
			echo "no source gave a domain: the previous list is kept ($cnt domains in $OUT)"
		else
			echo "no source gave a domain: no list is written"
		fi
	elif cmp -s "$WORK/out" "$OUT"; then
		chmod 644 "$OUT"
		echo "list unchanged: $cnt domains in $OUT"
	else
		cp -f "$WORK/out" "$OUT.new" && chmod 644 "$OUT.new" && mv -f "$OUT.new" "$OUT"
		echo "list written: $cnt domains in $OUT"
		zap_log "external host lists: $cnt domains from $ok/$total sources"
	fi
	{
		echo "LAST=$(date '+%Y-%m-%d %H:%M:%S')"
		echo "ENTRIES=$cnt"
		echo "SOURCES=$total"
		echo "FAILED=$failed"
		cat "$WORK/state"
	} > "$STATE"
	[ "$failed" = 0 ]
}

case "$1" in
	update)
		if [ -f $LOCK ] && kill -0 "$( cat $LOCK 2>/dev/null )" 2>/dev/null; then
			echo "ERROR: an update is already running"
			exit 3
		fi
		echo $$ > $LOCK
		do_update
		rc=$?
		rm -rf "$WORK" $LOCK
		exit $rc
		;;
	status)
		echo "FILE=$OUT"
		if [ -f "$OUT" ]; then
			echo "FILE_ENTRIES=$( wc -l < "$OUT" )"
		else
			echo "FILE_ENTRIES=0"
		fi
		[ -f $STATE ] && cat $STATE
		exit 0
		;;
	*)
		echo "usage: hostlist-ext.sh update | status"
		exit 2
		;;
esac
