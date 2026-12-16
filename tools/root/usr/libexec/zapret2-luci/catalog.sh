#!/bin/sh

EXE_DIR=$(cd "$(dirname "$0")" 2>/dev/null || exit 1; pwd)
[ -f "$EXE_DIR/comfunc.sh" ] || { echo "ERROR: file $EXE_DIR/comfunc.sh not found!"; exit 1; }
. $EXE_DIR/comfunc.sh

GH_API="${CATALOG_GH_API:-https://api.github.com}"
GH_RAW="${CATALOG_GH_RAW:-https://raw.githubusercontent.com}"
GH_GIT="${CATALOG_GH_GIT:-https://github.com}"
PLUGIN_CATALOG=/usr/share/zapret2-luci/strategies.txt
OUT=$CATALOG_EXT
REJ=$CATALOG_EXT_DIR/catalog-ext.rejected
STATE=$CATALOG_EXT_DIR/catalog-ext.state
CACHE=$CATALOG_EXT_DIR/catalog-src
WORK=/tmp/zapret2.d/catalog.$$
LOCK=/tmp/zapret2.d/catalog.lock
CURL_TIMEOUT=60
MAX_FILE=4194304        # one catalog file
MAX_TREE=16777216       # the GitHub tree listing
MAX_FILES=100           # catalog files per source
MAX_BLOB=16384          # nfqws2 MAX_BLOB_SIZE
CHUNK=200               # strategies per nfqws2 check

valid_url()
{
	echo "$1" | grep -qE '^https?://[A-Za-z0-9.-]+(:[0-9]+)?(/[A-Za-z0-9._~%/?=&+,;:@!*()-]*)?$'
}

src_id() { echo "$1" | md5sum | cut -c1-12; }

configured_sources()
{
	if uci -q get $ZAPRET_CFG_SEC.CATALOG_SRC >/dev/null; then
		uci -q get $ZAPRET_CFG_SEC.CATALOG_SRC | tr ' ' '\n' | grep -vx 'none' | grep -vx 'user' | grep -v '^$'
	else
		echo "$DEFAULT_SRC" | tr ' ' '\n'
	fi
	[ -n "$( user_files )" ] && echo user
	return 0
}

fetch()
{
	local code rc
	code=$( curl -sL --connect-timeout 10 --max-time $CURL_TIMEOUT --max-filesize $3 -A "luci-app-zapret2" \
		-o "$2" -w '%{http_code}' "$1" 2>/dev/null )
	rc=$?
	case $rc in 5|6|7|28|35) case "$1" in "$GH_API"/*|"$GH_RAW"/*) touch "$WORK/gh.down" ;; esac ;; esac
	[ $rc = 0 ] && [ "$code" = 200 ] && [ "$( wc -c < "$2" )" -le "$3" ]
}

gh_spec()
{
	local line
	line=$( registry | awk -F'|' -v I="$1" '$1 == I' )
	if [ -n "$line" ]; then
		echo "$( echo "$line" | cut -d'|' -f3 | tr '/' ' ' ) $( echo "$line" | cut -d'|' -f4 )"
	else
		echo "$1" | sed -nr 's#^https://github\.com/([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)(/tree/([A-Za-z0-9_./-]+))?/?$#\1 \2 \4#p'
	fi
}

src_sig()
{
	local u=$1 s o r ref h rc
	[ "$u" = user ] && return 0
	s=$( gh_spec "$1" )
	if [ -z "$s" ]; then
		h=$( curl -sIL --connect-timeout 10 --max-time 20 -A "luci-app-zapret2" -w '\n%{http_code}' "$1" 2>/dev/null ) || return 0
		[ "$( echo "$h" | tail -n 1 )" = 200 ] || return 0
		h=$( echo "$h" | tr -d '\r' | awk '/^HTTP\// { s = "" } tolower($1) ~ /^(etag|last-modified):$/ { s = s $0 "\n" } END { printf "%s", s }' )
		[ -n "$h" ] && echo "$h" | md5sum | cut -c1-32
		return 0
	fi
	set -- $s
	o=$1; r=${2%.git}; ref=${3:-HEAD}
	if [ "$ref" = local ]; then
		[ -f "$LOCAL_SOURCES/$u.tar.gz" ] && md5sum < "$LOCAL_SOURCES/$u.tar.gz" | cut -c1-32
		return 0
	fi
	[ -f "$WORK/gh.down" ] && return 2
	echo "$ref" | grep -qxE '[0-9a-f]{40}' && { echo "$ref"; return 0; }
	curl -sL --connect-timeout 10 --max-time 20 --max-filesize 1048576 -A "luci-app-zapret2" \
		-o "$WORK/refs.$$" "$GH_GIT/$o/$r.git/info/refs?service=git-upload-pack" 2>/dev/null
	rc=$?
	h=$( tr -d '\000' < "$WORK/refs.$$" 2>/dev/null ); rm -f "$WORK/refs.$$"
	case $rc in 5|6|7|28|35) touch "$WORK/gh.down"; return 2 ;; esac
	[ $rc = 0 ] || return 0
	if [ "$ref" = HEAD ]; then
		echo "$h" | grep -oE '[0-9a-f]{40} HEAD' | head -n 1 | cut -c1-40
	else
		echo "$h" | grep -oE "[0-9a-f]{40} refs/(heads|tags)/$ref\$" | head -n 1 | cut -c1-40
	fi
	return 0
}

blobs_here()
{
	local b
	for b in $( grep -oE 'ext_[A-Za-z0-9_]+' "$1" | sort -u ); do
		[ -f "$CATALOG_BLOBS/$b.bin" ] || return 1
	done
	return 0
}

lua_functions()
{
	local f re='^function \([A-Za-z0-9_]*\)(ctx, *desync).*'
	[ "$1" = all ] && re='^function \([A-Za-z0-9_]*\)(.*'
	for f in "$ZAPRET_BASE"/lua/zapret-lib.lua* "$ZAPRET_BASE"/lua/zapret-antidpi.lua* "$ZAPRET_BASE"/lua/zapret-auto.lua* "$Z2L_LUA_SRC"; do
		[ -f "$f" ] || continue
		case "$f" in
			*.gz) gunzip -c "$f" 2>/dev/null ;;
			*)    cat "$f" ;;
		esac
	done | sed -n "s/$re/\\1/p" | sort -u | tr '\n' ' '
}

ini_entries()
{
	tr -d '\r' < "$1" | awk -v K="$2" -v O="$3" '
		function flush() {
			if (K != "-" && id != "" && act != "") {
				o = O "/" id
				gsub(/[^A-Za-z0-9._\/:-]/, "_", o)
				print "E|" K "|" rank "|" o "|" act
			}
			act = ""; rank = 3
		}
		BEGIN { rank = 3 }
		/^[[:blank:]]*\[[^]]*\][[:blank:]]*$/ {
			flush()
			id = $0; sub(/^[[:blank:]]*\[/, "", id); sub(/\][[:blank:]]*$/, "", id)
			next
		}
		/^[[:blank:]]*[#;]/ { next }
		/^[[:blank:]]*--/ {
			n = split($0, w, /[[:blank:]]+/)
			for (i = 1; i <= n; i++) {
				if (w[i] == "") continue
				if (w[i] ~ /^--blob=/) {
					d = substr(w[i], 8); c = index(d, ":")
					if (c > 1) print "D|" substr(d, 1, c - 1) "|" substr(d, c + 1)
					continue
				}
				act = act (act == "" ? "" : " ") w[i]
			}
			next
		}
		/^[[:blank:]]*label[[:blank:]]*=/ {
			v = $0; sub(/^[^=]*=[[:blank:]]*/, "", v); sub(/[[:blank:]]+$/, "", v)
			rank = 3
			if (v == "recommended") rank = 0
			if (v == "stable") rank = 1
			if (v == "stock") rank = 2
			if (v == "experimental") rank = 4
			if (v == "caution") rank = 5
			if (v == "game") rank = 6
		}
		END { flush() }'
}

kind_of()
{
	case "${1##*/}" in
		tcp*.txt) echo tls ;;
		udp*.txt) echo quic ;;
		voice*.txt|discord_voice*.txt) echo voice ;;
		*)        echo - ;;
	esac
}

registry()
{
	cat <<'EOF'
z2k|necronicle/z2k: autocircular profiles RKN, YouTube, googlevideo, QUIC (sub-strategies)|necronicle/z2k|z2k-enhanced|strats_new2.txt:summary quic_strats.ini:argsini:quic files/S99zapret2.new:blobs
keenetic|nfqws/nfqws2-keenetic: default config (circular TLS, QUIC)|nfqws/nfqws2-keenetic|master|etc/nfqws2/nfqws2.conf:shellvars
blockcheckw|rcd27/blockcheckw: generated TLS 1.3 strategy list|rcd27/blockcheckw|main|strategies/tls13.txt:lines:tls
flowseal|klaymm/nfqws2-router: the Flowseal strategy sets as nfqws2 configs (YouTube, Discord, general)|klaymm/nfqws2-router|main|nfqws2.conf:blobs strategies/:shellall
kinlay|kinlay0/zapret2-discord-youtube-strats: Discord and YouTube strategy sets for zapret2 (winws2 presets)|kinlay0/zapret2-discord-youtube-strats|main|lua/blobs.lua:luablobs ./:bat
zemidala|zemidala/nfqws2-strategies: strategies by provider (AS number), reported by users; downloaded when switched on, not shipped|zemidala/nfqws2-strategies|main|data/:auto
youtubediscord|youtubediscord/zapret: removed from GitHub; its archived catalogs and presets ship with this package|youtubediscord/zapret|local|winws2/:ini strategies/:ini presets/:profiles
EOF
}
DEFAULT_SRC="z2k keenetic blockcheckw flowseal kinlay youtubediscord"
CATALOG_USER=$CATALOG_EXT_DIR/catalog-user

user_files() { ls "$CATALOG_USER" 2>/dev/null | grep -E '^[A-Za-z0-9._-]+\.txt$'; }

valid_src()
{
	[ "$1" = user ] && return 0
	registry | awk -F'|' -v I="$1" '$1 == I { f = 1 } END { exit !f }' && return 0
	valid_url "$1"
}

urlpath() { echo "$1" | sed 's/%/%25/g; s/ /%20/g; s/&/%26/g; s/+/%2B/g; s/(/%28/g; s/)/%29/g; s/,/%2C/g'; }

blob_decls()
{
	tr -d '\r' < "$1" | awk '
		{
			line = $0
			if (match(line, /^[[:blank:]]*[A-Za-z_][A-Za-z0-9_]*="[^"]*"/)) {
				a = substr(line, RSTART, RLENGTH); sub(/^[[:blank:]]*/, "", a)
				c = index(a, "="); v = substr(a, c + 2); sub(/"$/, "", v)
				var[substr(a, 1, c - 1)] = v
			}
			while (match(line, /--blob=[A-Za-z_][A-Za-z0-9_]*:[^[:blank:]"]+/)) {
				t = substr(line, RSTART + 7, RLENGTH - 7); line = substr(line, RSTART + RLENGTH)
				c = index(t, ":"); n = substr(t, 1, c - 1); v = substr(t, c + 1)
				if (v ~ /^@\$/) {
					r = substr(v, 3); gsub(/[{}]/, "", r)
					if (r in var) v = "@" var[r]
				}
				print "D|" n "|" v
			}
		}'
}

profile_entries()
{
	awk -v H="$1" -v O="$2" '
		function port443(v,    a, n, i, r) {
			if (v == "*") return 1
			n = split(v, a, ",")
			for (i = 1; i <= n; i++) {
				if (a[i] == "443") return 1
				if (split(a[i], r, "-") == 2 && r[1] + 0 <= 443 && r[2] + 0 >= 443) return 1
			}
			return 0
		}
		function kindof(p,    n, t, i, l7, tcp, udp, k, pl) {
			n = split(p, t, " "); l7 = tcp = udp = pl = ""
			for (i = 1; i <= n; i++) {
				if (t[i] ~ /^--filter-l7=/) l7 = substr(t[i], 13)
				if (t[i] ~ /^--filter-tcp=/) tcp = substr(t[i], 14)
				if (t[i] ~ /^--filter-udp=/) udp = substr(t[i], 14)
				if (t[i] ~ /^--payload=/) pl = pl "," substr(t[i], 11)
			}
			if (tcp == "" && (("," l7 ",") ~ /,(discord|stun),/ || (l7 == "" && udp != "" && !port443(udp) && (pl ",") ~ /,(discord_ip_discovery|stun),/))) return "voice"
			if (tcp != "" && !port443(tcp) && ("," tcp ",") ~ /,(2053|2083|2087|2096|8443),/) return "vtls"
			if (l7 != "") {
				l7 = "," l7 ","
				if (l7 ~ /,tls,/ && (tcp == "" || port443(tcp))) return "tls"
				if (l7 ~ /,quic,/ && (udp == "" || port443(udp))) return "quic"
				return ""
			}
			if (udp != "") return port443(udp) ? "quic" : ""
			if (tcp != "") return port443(tcp) ? "tls" : ""
			return (H == "-") ? "" : H
		}
		function isact(x) { return x ~ /^--(payload|lua-desync|in-range|out-range)=/ }
		function emit(k, o, a) { if (a != "") print "E|" k "|3|" o "|" a }
		{
			if (substr($0, 1, 2) == "@@") {
				c1 = index($0, "\t"); r = substr($0, c1 + 1); c2 = index(r, "\t")
				O = substr($0, 3, c1 - 3); H = substr(r, 1, c2 - 1); $0 = substr(r, c2 + 1)
			}
			gsub(/[[:blank:]]+/, " ")
			np = split($0, w, " ")
			nprof = 0; cur = ""
			for (i = 1; i <= np; i++) {
				if (w[i] ~ /^--new(=|$)/) { prof[++nprof] = cur; cur = ""; continue }
				cur = cur " " w[i]
			}
			prof[++nprof] = cur
			for (k = 1; k <= nprof; k++) {
				kind = kindof(prof[k])
				if (kind == "") continue
				o = O (nprof > 1 ? "#p" k : "")
				n = split(prof[k], t, " ")
				circ = 0
				for (i = 1; i <= n; i++) if (t[i] ~ /^--lua-desync=circular(:|$)/) { circ = i; break }
				if (!circ) {
					a = ""
					for (i = 1; i <= n; i++) if (isact(t[i])) a = a (a == "" ? "" : " ") t[i]
					emit(kind, o, a)
					continue
				}
				pl = ""; pre = ""
				for (i = 1; i < circ; i++) {
					if (t[i] ~ /^--payload=/) pl = t[i]
					else if (t[i] ~ /^--lua-desync=/) pre = pre " " t[i]
				}
				delete grp; maxs = 0
				for (i = circ + 1; i <= n; i++) {
					if (t[i] !~ /^--lua-desync=/) continue
					if (!match(t[i], /:strategy=[0-9]+/)) continue
					s = substr(t[i], RSTART + 10, RLENGTH - 10) + 0
					x = t[i]; gsub(/:strategy=[0-9]+/, "", x); gsub(/:final(:|$)/, ":", x); sub(/:$/, "", x)
					grp[s] = grp[s] " " x
					if (s > maxs) maxs = s
				}
				for (s = 1; s <= maxs; s++) {
					if (!(s in grp)) continue
					a = pl pre grp[s]; sub(/^ /, "", a)
					emit(kind, o "#" s, a)
				}
			}
		}'
}

AUTO_FILE=1048576

auto_files()
{
	awk -v P="$1" '
		{
			p = $0; if (P != "/" && index(p, P) != 1) next
			lp = tolower(p); n = split(lp, a, "/"); b = a[n]
			if (lp ~ /(^|\/)(node_modules|vendor|[.]git|[.]github|dist|build|locales?|i18n|lang|lists?|ipset|hostlists?|pending|tests?|images?|img|fonts?|assets)\//) next
			if (b !~ /[.](txt|ini|conf|cfg|bat|cmd|sh|json|list|md|lua|new)$/ && b !~ /^s[0-9][0-9]/) next
			if (b ~ /[.]lua$/ && b !~ /blob/) next
			if (b ~ /hostlist|ipset|domain|exclude|package|tsconfig|composer|license|changelog|manifest|version|readme/ && b !~ /strat/) next
			s = 0
			if (lp ~ /strat|preset|profile|general|nfqws|winws|zapret|blockcheck|config|(^|\/)as[0-9]+[.]/) s += 3
			if (b ~ /[.](bat|cmd|conf|ini|txt|json)$/) s += 2
			if (b ~ /[.]md$/) s -= 2
			if (b ~ /[.]lua$/) s += 9
			printf "%02d\t%s\n", 20 - s, p
		}' | sort | head -n $MAX_FILES | cut -f 2-
}

auto_text()
{
	tr -d '\r' < "$1" | awk -v O="$2" -v K="$3" '
		function flush(   t, lab, i, n, w, k) {
			t = buf; buf = ""; inq = 0
			if (t !~ /--lua-desync=/) return
			lab = ""
			if (match(t, /^[[:blank:]]*(export[[:blank:]]+|set[[:blank:]]+)?[A-Za-z_][A-Za-z0-9_]*=/)) {
				lab = substr(t, RSTART, RLENGTH - 1); sub(/^[[:blank:]]*(export[[:blank:]]+|set[[:blank:]]+)?/, "", lab)
			} else if (sect != "") lab = sect
			else lab = start
			t = substr(t, index(t, "--"))
			while (match(t, /"[^"]*"/)) { w[0] = substr(t, RSTART + 1, RLENGTH - 2); gsub(/[[:blank:]]+/, "_", w[0]); t = substr(t, 1, RSTART - 1) w[0] substr(t, RSTART + RLENGTH) }
			gsub(/["\047`]/, "", t)
			gsub(/%[A-Za-z0-9_~]+%/, "", t); gsub(/[$][{][A-Za-z0-9_]+[}]/, "", t); gsub(/[$][A-Za-z_][A-Za-z0-9_]*/, "", t)
			n = split(t, w, /[[:blank:]]+/); t = ""
			for (i = 1; i <= n; i++) { if (w[i] == "") continue; if (w[i] !~ /^--[a-z]/) break; t = t (t == "" ? "" : " ") w[i] }
			if (t !~ /--lua-desync=/ || t ~ /[|;&$(){}\\]/) return
			gsub(/[^A-Za-z0-9._-]/, "_", lab)
			if (++seen[lab] > 1) lab = lab "." seen[lab]
			k = K
			if (k == "" || k == "-") k = (t ~ /--payload=[^ ]*(discord|stun)/) ? "voice" : (t ~ /--payload=[^ ]*quic/) ? "quic" : "tls"
			print "@@" O "/" lab "\t" k "\t" t
		}
		{
			l = $0
			if (buf == "") {
				if (l ~ /^[[:blank:]]*\[[^]]+\][[:blank:]]*$/) { sect = l; gsub(/^[[:blank:]]*\[|\][[:blank:]]*$/, "", sect); next }
				if (l ~ /^[[:blank:]]*($|#|::|;|\/\/|[Rr][Ee][Mm][[:blank:]])/) next
				start = NR
			} else if (l ~ /^[[:blank:]]*($|#|::)/) { if (pend || inq) next }
			pend = sub(/[[:blank:]]*[\^\\][[:blank:]]*$/, "", l)
			q = gsub(/"/, "\"", l); if (q % 2) inq = !inq
			buf = buf " " l
			if (length(buf) > 200000) { buf = ""; inq = 0; pend = 0; next }
			if (pend || inq) next
			flush()
		}
		END { flush() }'
}

convert()
{
	local f=$1 fmt=$2 kind=$3 o=$4
	[ "$kind" = - ] && kind=
	case "$fmt" in ini|bat|luablobs|auto) ;; *) blob_decls "$f" ;; esac
	case "$fmt" in
		ini)
			[ -z "$kind" ] && kind=$( kind_of "${o##*:}.txt" )
			ini_entries "$f" "$kind" "$o"
			;;
		lines)
			tr -d '\r' < "$f" | awk -v K="${kind:-tls}" -v O="$o" '
				/^[[:blank:]]*--/ { sub(/^[[:blank:]]+/, ""); sub(/[[:blank:]]+$/, ""); print "E|" K "|3|" O "/" NR "|" $0 }'
			;;
		summary)
			tr -d '\r' < "$f" | awk '/ : nfqws2 / { n = $1; sub(/^.* : nfqws2 /, ""); print n "\t" $0 }' |
			while IFS="$TAB" read -r n p; do
				echo "$p" | profile_entries "${kind:--}" "$o/$( echo "$n" | tr -c 'A-Za-z0-9._\n-' '_' )"
			done
			;;
		argsini)
			tr -d '\r' < "$f" | awk '
				/^[[:blank:]]*\[[^]]*\]/ { n = $0; gsub(/^[[:blank:]]*\[|\].*$/, "", n) }
				/^[[:blank:]]*args[[:blank:]]*=/ { a = $0; sub(/^[^=]*=[[:blank:]]*/, "", a); print n "\t" a }' |
			while IFS="$TAB" read -r n p; do
				echo "$p" | profile_entries "${kind:--}" "$o/$( echo "$n" | tr -c 'A-Za-z0-9._\n-' '_' )"
			done
			;;
		shellvars)
			tr -d '\r' < "$f" | awk '
				{
					if (!inv) {
						if ($0 !~ /^[[:blank:]]*NFQWS_ARGS[A-Z0-9_]*="/) next
						n = $0; sub(/^[[:blank:]]*/, "", n); sub(/=.*/, "", n)
						rest = $0; sub(/^[^"]*"/, "", rest)
						inv = 1; buf = ""
					} else rest = $0
					if (index(rest, "\"")) { sub(/".*$/, "", rest); print n "\t" buf " " rest; inv = 0 }
					else buf = buf " " rest
				}' |
			while IFS="$TAB" read -r n p; do
				case "$n" in NFQWS_ARGS_IPSET|NFQWS_ARGS_CUSTOM) continue ;; esac
				echo "$p" | profile_entries "${kind:--}" "$o/$n"
			done
			;;
		shellall)
			tr -d '\r' < "$f" | awk '
				{
					if (!inv) {
						if ($0 !~ /^[[:blank:]]*NFQWS_ARGS[A-Z0-9_]*="/) next
						rest = $0; sub(/^[^"]*"/, "", rest)
						inv = 1; buf = ""
					} else rest = $0
					if (index(rest, "\"")) { sub(/".*$/, "", rest); print buf " " rest; inv = 0 }
					else buf = buf " " rest
				}' |
			while read -r p; do
				echo "$p" | profile_entries "${kind:--}" "$o"
			done
			;;
		bat)
			tr -d '\r' < "$f" | awk '
				{
					l = $0
					if (!on && l !~ /winws2[.]exe/) next
					if (on && l ~ /^[[:blank:]]*(::.*)?$/) next
					more = sub(/[[:blank:]]*[\^][[:blank:]]*$/, "", l)
					if (!on) { on = 1; sub(/^.*winws2[.]exe"?/, "", l); buf = "" }
					buf = buf " " l
					if (more) next
					gsub(/"/, "", buf); gsub(/%[A-Za-z0-9_~]+%/, "", buf)
					print buf; on = 0
				}
				END { if (on) { gsub(/"/, "", buf); gsub(/%[A-Za-z0-9_~]+%/, "", buf); print buf } }' > "$f.c"
			blob_decls "$f.c"
			while read -r p; do
				echo "$p" | profile_entries "${kind:--}" "$o"
			done < "$f.c"
			;;
		profiles)
			tr -d '\r' < "$f" | sed 's/[[:blank:]]#.*$//; /^[[:blank:]]*#/d' | tr '\n' ' ' |
				{ cat; echo; } | profile_entries "${kind:--}" "$o"
			;;
		auto)
			case "$o" in *blob*) [ "$( head -c 20 "$f" | tr -d ' \t\r\n' | cut -c1 )" = "{" ] || { convert "$f" luablobs "$kind" "$o"; return; } ;; esac
			case "$( head -c 200 "$f" | tr -d ' \t\r\n' | cut -c1 )" in
				"{"|"[")
					if command -v ucode >/dev/null 2>&1 && ucode /usr/share/zapret2-luci/catjson.uc "$f" "$o" > "$f.c" 2>/dev/null; then
						profile_entries - "$o" < "$f.c"; return
					fi
					;;
			esac
			if grep -qiE 'winws2?[.]exe|^@echo off' "$f"; then
				tr -d '\r"' < "$f" | sed 's/%[A-Za-z0-9_~]*%//g' > "$f.c"
				blob_decls "$f.c"
			else
				blob_decls "$f"
			fi
			auto_text "$f" "$o" "${kind:--}" | profile_entries - "$o"
			;;
		luablobs)
			tr -d '\r' < "$f" | awk 'match($0, /^[[:blank:]]*[A-Za-z_][A-Za-z0-9_]*[[:blank:]]*=[[:blank:]]*"[A-Za-z0-9._-]+[.]bin"/) {
				l = substr($0, RSTART, RLENGTH); gsub(/[[:blank:]"]/, "", l); c = index(l, "=")
				print "D|" substr(l, 1, c - 1) "|@" substr(l, c + 1) }'
			;;
		blobs) ;;
	esac
}

LOCAL_SOURCES=/usr/share/zapret2-luci/sources

get_file()
{
	local base
	base=$( cat "$1/rawbase" )
	case "$base" in
		local:*)
			base=${base#local:}
			[ -f "$base/$2" ] && [ "$( wc -c < "$base/$2" )" -le "$4" ] && cp -f "$base/$2" "$3"
			;;
		*)
			fetch "$base/$( urlpath "$2" )" "$3" "$4"
			;;
	esac
}

fetch_source()
{
	local u=$1 d=$2 line spec o r ref k p fmt kind pat stem name f
	: > "$d/entries"; : > "$d/paths"; : > "$d/files"
	if [ "$u" = user ]; then
		for f in $( user_files ); do
			[ "$( wc -c < "$CATALOG_USER/$f" )" -le $MAX_FILE ] || continue
			kind=tls; case "$f" in udp*|*quic*) kind=quic ;; esac
			convert "$CATALOG_USER/$f" lines $kind "user:${f%.txt}" >> "$d/entries"
		done
		grep -q '^E|' "$d/entries" || { echo "no strategies found in $CATALOG_USER"; return 1; }
		return 0
	fi
	line=$( registry | awk -F'|' -v I="$u" '$1 == I' )
	if [ -n "$line" ]; then
		spec=$( echo "$line" | cut -d'|' -f5 )
		set -- $( echo "$line" | cut -d'|' -f3 | tr '/' ' ' ) $( echo "$line" | cut -d'|' -f4 )
		o=$1; r=$2; ref=$3; name=$u
	else
		spec=$( echo "$u" | sed -nr 's#^https://github\.com/([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)(/tree/([A-Za-z0-9_./-]+))?/?$#\1 \2 \4#p' )
		if [ -n "$spec" ]; then
			set -- $spec
			o=$1; r=${2%.git}; ref=${3:-HEAD}; name=$r
			spec="catalogs/:ini"
		else
			fetch "$u" "$d/f1" $MAX_FILE || { echo "download failed"; return 1; }
			if head -c 2048 "$d/f1" | grep -qiE '<(!doctype|html|head|body)'; then
				echo "an HTML page, not a catalog"; return 1
			fi
			f=${u##*/}; stem=${f%.txt}
			if grep -qE '^[[:blank:]]*\[[^]]*\][[:blank:]]*$' "$d/f1"; then
				[ "$( kind_of "$u" )" = - ] && { echo "an INI catalog file name must start with tcp, udp or voice and end with .txt"; return 1; }
				convert "$d/f1" ini "" "$stem" >> "$d/entries"
			else
				kind=tls; case "$f" in udp*|*quic*) kind=quic ;; esac
				if grep -qE '^[[:blank:]]*--' "$d/f1"; then convert "$d/f1" lines $kind "$stem" >> "$d/entries"
				else case "$f" in udp*|*quic*) ;; *) kind= ;; esac; convert "$d/f1" auto "$kind" "${f%.*}" >> "$d/entries"; fi
			fi
			grep -q '^E|' "$d/entries" || { echo "no strategies found"; return 1; }
			return 0
		fi
	fi
	if [ "$ref" = local ]; then
		mkdir -p "$d/repo"
		tar -xzf "$LOCAL_SOURCES/$u.tar.gz" -C "$d/repo" 2>/dev/null ||
			{ echo "the archived copy $LOCAL_SOURCES/$u.tar.gz cannot be read"; return 1; }
		( cd "$d/repo" && find . -type f ) | sed 's#^\./##' |
			grep -E '^[A-Za-z0-9._/ ()&+,-]+$' | grep -v '\.\.' > "$d/paths"
		echo "local:$d/repo" > "$d/rawbase"
	else
		fetch "$GH_API/repos/$o/$r/git/trees/$ref?recursive=1" "$d/tree.json" $MAX_TREE ||
			{ echo "the GitHub tree of $o/$r cannot be read"; return 1; }
		grep -oE '"path": *"[^"]*"' "$d/tree.json" | sed 's/^"path": *"//; s/"$//' |
			grep -E '^[A-Za-z0-9._/ ()&+,-]+$' | grep -v '\.\.' > "$d/paths"
		echo "$GH_RAW/$o/$r/$ref" > "$d/rawbase"
	fi
	[ -n "$line" ] || grep -qE '^catalogs/.*[.]txt$' "$d/paths" || spec="/:auto"
	for k in $spec; do
		pat=${k%%:*}; fmt=${k#*:}; kind=
		case "$fmt" in *:*) kind=${fmt#*:}; fmt=${fmt%%:*} ;; esac
		case "$fmt" in shellall) f=conf ;; bat) f=bat ;; *) f=txt ;; esac
		if [ "$fmt" = auto ]; then
			auto_files "$pat" < "$d/paths" | awk -v K="${kind:--}" -v P="$pat" '{ print $0 "\t" "auto" "\t" K "\t" P }' >> "$d/files"
			continue
		fi
		case "$pat" in
			./) awk -v X="$f" 'index($0, "/") == 0 && $0 ~ ("\\." X "$")' "$d/paths" ;;
			*/) awk -v P="$pat" -v X="$f" 'index($0, P) == 1 && $0 ~ ("\\." X "$") { n = split($0, a, "/"); if (a[n] !~ /^_/) print }' "$d/paths" ;;
			*)  grep -xF "$pat" "$d/paths" ;;
		esac | awk -v F="$fmt" -v K="${kind:--}" -v P="$pat" '{ print $0 "\t" F "\t" K "\t" P }' >> "$d/files"
	done
	[ -s "$d/files" ] || { echo "none of the expected files is in $o/$r"; return 1; }
	k=0
	while IFS="$TAB" read -r p fmt kind pat; do
		k=$((k + 1))
		[ $k -gt $MAX_FILES ] && break
		if [ "$fmt" = auto ]; then get_file "$d" "$p" "$d/f$k" $AUTO_FILE || continue
		else get_file "$d" "$p" "$d/f$k" $MAX_FILE || { echo "download failed: $p"; return 1; }; fi
		case "$pat" in */) stem=${p#$pat} ;; *) stem=${p##*/} ;; esac
		stem=$( echo "${stem%.*}" | tr -c 'A-Za-z0-9._/\n-' '_' )
		convert "$d/f$k" "$fmt" "$kind" "$name:$stem" >> "$d/entries"
	done < "$d/files"
	grep -q '^E|' "$d/entries" || { echo "no strategies found"; return 1; }
	return 0
}

resolve_blobs()
{
	local d=$1 name val f b p
	: > "$d/blobmap"
	grep '^E|' "$d/entries" | cut -d'|' -f5- |
		grep -oE '((blob|pattern|seqovl_pattern|fallback)=|=#)[A-Za-z_][A-Za-z0-9_]*' | sed 's/^[a-z_]*=//; s/^#//' | sort -u |
	while read -r name; do
		case "$name" in fake_default_tls|fake_default_http|fake_default_quic) continue ;; esac
		echo "$name" | grep -qE '^[A-Za-z_][A-Za-z0-9_]{0,40}$' || continue
		val=$( awk -F'|' -v N="$name" '$1 == "D" && $2 == N { v = $3 } END { print v }' "$d/entries" )
		[ -n "$val" ] || continue          # not declared: the lint says so
		case "$val" in
			0x*) echo "$name|$val" >> "$d/blobmap"; continue ;;
			@*)  f=${val#@} ;;
			*)   echo "$name|!unsupported blob declaration: $name" >> "$d/blobmap"; continue ;;
		esac
		b=${f##*/}
		if ! echo "$b" | grep -qE '^[A-Za-z0-9._-]+$'; then
			echo "$name|!bad blob file name: $name" >> "$d/blobmap"; continue
		fi
		rm -f "$WORK/blob.tmp"
		if [ -f "$ZAPRET_BASE/files/fake/$b" ]; then
			cp -f "$ZAPRET_BASE/files/fake/$b" "$WORK/blob.tmp"
		elif [ -s "$d/paths" ]; then
			p=$( awk -v B="$b" '{ n = split($0, a, "/"); if (a[n] == B) { print; exit } }' "$d/paths" )
			if [ -z "$p" ]; then
				echo "$name|!blob file not in the source: $b" >> "$d/blobmap"; continue
			fi
			get_file "$d" "$p" "$WORK/blob.tmp" $MAX_BLOB ||
				{ echo "$name|!blob file download failed or too large: $b" >> "$d/blobmap"; continue; }
		else
			echo "$name|!blob file not available: $b" >> "$d/blobmap"; continue
		fi
		if [ ! -s "$WORK/blob.tmp" ] || [ "$( wc -c < "$WORK/blob.tmp" )" -gt $MAX_BLOB ]; then
			echo "$name|!blob file empty or too large: $b" >> "$d/blobmap"; continue
		fi
		if [ -f "$WORK/blobs/ext_$name.bin" ] && ! cmp -s "$WORK/blob.tmp" "$WORK/blobs/ext_$name.bin"; then
			echo "$name|!blob differs between sources: $name" >> "$d/blobmap"; continue
		fi
		cp -f "$WORK/blob.tmp" "$WORK/blobs/ext_$name.bin"
		echo "$name|@ext_$name" >> "$d/blobmap"
	done
}

lint()
{
	local d=$1
	awk -F'|' -v FUNCS="$LUA_FUNCS" -v ALLF="$LUA_ALL" -v MAP="$d/blobmap" -v OK="$d/ok" -v REJ="$d/rej" '
		BEGIN {
			n = split(FUNCS, a, " "); for (i = 1; i <= n; i++) F[a[i]] = 1
			n = split(ALLF, a, " "); for (i = 1; i <= n; i++) AF[a[i]] = 1
			while ((getline l < MAP) > 0) { c = index(l, "|"); M[substr(l, 1, c - 1)] = substr(l, c + 1) }
			BUILTIN["fake_default_tls"] = BUILTIN["fake_default_http"] = BUILTIN["fake_default_quic"] = 1
			MRK = "^(-?[0-9]+|(method|host|endhost|sld|endsld|midsld|sniext|extlen)([+-][0-9]+)?)$"
		}
		function rej(r) { if (why == "") why = r }
		$1 != "E" { next }
		{
			kind = $2; rank = $3; origin = $4
			act = substr($0, length($1) + length($2) + length($3) + length($4) + 5)
			why = ""; out = ""; tech = ""; active = 0; sent = 0; hit = 0; pls = ""
			want = (kind == "tls" || kind == "vtls") ? "tls_client_hello" : ((kind == "voice") ? "discord_ip_discovery,stun" : "quic_initial")
			delete made; delete seen
			if (act !~ /^--[A-Za-z0-9 _.,:=+\/<>@%#~!-]*$/) rej("unsupported characters")
			n = split(act, w, " ")
			cur = want
			pre = 0
			for (i = 1; i <= n && w[i] !~ /^--lua-desync=/; i++) if (w[i] ~ /^--payload=/) pre = 1
			if (!pre) out = " --payload=" want
			for (i = 1; i <= n; i++) {
				if (w[i] ~ /^--lua-desync=tls_client_hello_clone:/ && match(w[i], /:blob=[A-Za-z0-9_]+/))
					made[substr(w[i], RSTART + 6, RLENGTH - 6)] = 1
				if (w[i] ~ /^--lua-desync=z2l_tls_mod:/ && match(w[i], /:to=[A-Za-z0-9_]+/))
					made[substr(w[i], RSTART + 4, RLENGTH - 4)] = 1
			}
			for (i = 1; i <= n && why == ""; i++) {
				t = w[i]
				if (t ~ /^--payload=/) {
					cur = substr(t, 11)
					pls = pls (pls == "" ? "" : " ") cur
					out = out " " t; continue
				}
				if (t ~ /^--(in-range|out-range)=/) { out = out " " t; continue }
				if (t !~ /^--lua-desync=/) { o = t; sub(/=.*/, "", o); rej("not a strategy option: " o); break }
				m = split(substr(t, 14), arg, ":")
				fn = arg[1]
				if (!(fn in F)) { rej("unknown function: " fn " (not in the stock zapret2 Lua)"); break }
				if (fn == "luaexec") { rej("luaexec: runs arbitrary Lua code"); break }
				if (fn ~ /^(pktdebug|argdebug|posdebug|detect_payload_str|orchestrate|desync_orchestrator_example)$/) { rej("debug function: " fn); break }
				if (fn == "drop" && !sent) { rej("drop: the packet is dropped and never sent, the connection breaks"); break }
				if (fn ~ /^(syndata|synack|synack_split|wsize|wssize|wssize_fixer|oob)$/) { rej("phase-zero technique: " fn " (acts before the hostname is known; wsize/wssize also cut the speed)"); break }
				if (fn ~ /^(circular|condition|per_instance_condition|stopif|repeater)$/) { rej("orchestrator: " fn " (switches strategies by itself, cannot be measured as one)"); break }
				if ((kind == "tls" || kind == "vtls") && fn ~ /^(udplen|dht_dn)$/) { rej("UDP-only function: " fn); break }
				if (fn ~ /^http_/) { rej("HTTP-only function: " fn); break }
				if (kind == "quic" && fn !~ /^(fake|udplen|send|pktmod|pass|drop)$/) { rej("not a QUIC function: " fn); break }
				if (kind == "voice" && fn !~ /^(fake|udplen|send|pktmod|pass|drop)$/) { rej("not a UDP function: " fn); break }
				s = fn; ipl = cur
				for (j = 2; j <= m; j++) {
					k = arg[j]; v = ""
					c = index(k, "=")
					if (c) { v = substr(k, c + 1); k = substr(k, 1, c - 1) }
					if (c && k ~ /^(blob|pattern|seqovl_pattern|fallback)$/ && !(fn == "tls_client_hello_clone" && k == "blob")) {
						if (v ~ /^0x/) {
							if (v !~ /^0x([0-9a-fA-F][0-9a-fA-F])+$/) { rej("bad hex blob: " v); break }
						} else if (!(v in BUILTIN) && !(v in made)) {
							if (!(v in M)) { rej("blob not declared by the source: " v); break }
							r = M[v]
							if (r ~ /^!/) { rej(substr(r, 2)); break }
							v = (r ~ /^@/) ? substr(r, 2) : r
						}
					}
					if (c && k == "pos") {
						q = split(v, mk, ",")
						for (x = 1; x <= q; x++) if (mk[x] !~ MRK) { rej("bad marker: pos=" v); break }
						if (why != "") break
					}
					if (c && k == "seqovl" && v ~ /^#[A-Za-z_][A-Za-z0-9_]*$/) {
						b = substr(v, 2)
						if (!(b in BUILTIN) && !(b in made)) {
							if (!(b in M)) { rej("blob not declared by the source: " b); break }
							r = M[b]
							if (r ~ /^!/) { rej(substr(r, 2)); break }
							if (r !~ /^@/) { rej("length of an inline hex blob: " v); break }
							v = "#" substr(r, 2)
						}
					} else if (c && k ~ /^(seqovl|midhost)$/ && v !~ MRK) { rej("bad marker: " k "=" v); break }
					if (c && k ~ /^(ip_ttl|ip6_ttl)$/ && (v !~ /^[0-9]+$/ || v + 0 > 255)) { rej("not a TTL: " k "=" v " (nfqws2 raises an error on every packet)"); break }
					if (c && k ~ /^(ip_autottl|ip6_autottl)$/) {
						if (v !~ /^[-+]?[0-9]+,[0-9]+-[0-9]+$/) { rej("bad autottl: " k "=" v " (expected delta,min-max)"); break }
						nat = split(v, at, /[,-]/); q = at[nat - 1] + 0
						if (q > at[nat] + 0) { rej("bad autottl: " k "=" v " (min > max)"); break }
					}
					if (c && k == "repeats" && v !~ /^[0-9]+$/) { rej("not a number: " k "=" v); break }
					if (c && k == "fool" && !(v in AF)) { rej("unknown fooling function: " v " (not in the stock zapret2 Lua)"); break }
					if (c && k == "payload") ipl = v
					if (c && k ~ /^(tcp_seq|tcp_ack|tcp_ts)$/ && v !~ /^-?[0-9]+$/) { rej("not a number: " k "=" v); break }
					s = s ":" k (c ? "=" v : "")
				}
				if (why != "") break
				out = out " --lua-desync=" s
				if (fn ~ /^(send|tcpseg|multisplit|multidisorder|multidisorder_legacy|fakedsplit|fakeddisorder|hostfakesplit|udplen)$/) sent = 1
				if (fn !~ /^(pass|tls_client_hello_clone|drop|z2l_tls_mod)$/) {
					active = 1
					v = "," ipl ","
					if (v ~ ("," want ",") || v ~ /,(all|known),/ || (kind == "voice" && v ~ /,(discord_ip_discovery|stun),/)) hit = 1
					if (!(fn in seen)) { seen[fn] = 1; tech = tech (tech == "" ? "" : "+") fn }
				}
			}
			if (why == "" && !active) rej("does nothing (pass only)")
			if (why == "" && !hit) rej("payload: " pls " never matches " want)
			gsub(/\|/, "/", origin)
			if (why != "") {
				gsub(/\|/, "/", why)
				print origin "|" why "|" act > REJ
				next
			}
			sub(/^ /, "", out)
			print "A|" kind "|" tech "|" out "|" origin "|" rank > OK
		}' "$d/entries"
	touch "$d/ok" "$d/rej"
}

engine_stamp()
{
	{ "$ZAPRET_BASE/nfq2/nfqws2" --version 2>&1 | head -n 3; cat "$ZAPRET_BASE"/lua/*.lua 2>/dev/null; } | md5sum | cut -c1-32
}

engine_check()
{
	local in=$1 okf=$2 rejf=$3 stamp cache todo n k jobs c rc
	: > "$okf"; : > "$rejf"
	cp -f "$ZAPRET_CONFIG" "$WORK/cfg" 2>/dev/null || return 2
	cfg_file_set_param "$WORK/cfg" NFQWS2_ENABLE 1 || return 2
	stamp=$( engine_stamp )
	cache="$CACHE/engine.$stamp"
	[ -s "$cache" ] || gunzip -c "/usr/share/zapret2-luci/catalog-engine.$stamp.gz" > "$cache" 2>/dev/null || : > "$cache"
	awk -F'|' -v C="$cache" -v OK="$WORK/e.cached.ok" -v RJ="$rejf" -v TODO="$WORK/e.todo" '
		BEGIN { while ((getline l < C) > 0) { split(l, f, "|"); k = f[2] "|" f[3]
		        if (f[1] == "ok") ok[k] = 1; else if (f[1] == "rej" && l !~ /not accessible|z2l_/) rj[k] = substr(l, length(f[1] f[2] f[3]) + 4) } }
		{ k = $2 "|" $4
		  if (k in ok) print sprintf("%07d", NR) "|" $0 > OK
		  else if (k in rj) print $5 "|" rj[k] "|" $4 > RJ
		  else print sprintf("%07d", NR) "|" $0 > TODO }' "$in"
	touch "$WORK/e.cached.ok" "$WORK/e.todo"
	todo=$( grep -c . "$WORK/e.todo" )
	echo "  $( grep -c . "$WORK/e.cached.ok" ) known from the previous check, $todo to check"
	jobs=$( grep -c '^processor' /proc/cpuinfo 2>/dev/null ); jobs=$(( ${jobs:-1} - 1 ))
	[ $jobs -lt 1 ] && jobs=1; [ $jobs -gt 3 ] && jobs=3
	[ -n "$CHECK_JOBS" ] && jobs=$CHECK_JOBS
	rm -f "$WORK"/e.c.*
	awk -v C=$CHUNK -v P="$WORK/e.c." '{ f = sprintf("%s%03d", P, int((NR - 1) / C)); print > f }' "$WORK/e.todo"
	n=0; k=0
	for c in "$WORK"/e.c.[0-9][0-9][0-9]; do
		[ -f "$c" ] || continue
		( check_split "$c" "${c##*.}" "$c.ok" "$c.rej"; echo $? > "$c.rc" ) &
		k=$((k + 1)); n=$(( n + $( wc -l < "$c" ) ))
		if [ $k -ge $jobs ]; then
			wait; k=0
			echo "  checked $n of $todo"
		fi
	done
	wait
	rc=0
	for c in "$WORK"/e.c.[0-9][0-9][0-9]; do
		[ -f "$c" ] || continue
		[ "$( cat "$c.rc" 2>/dev/null )" = 2 ] && rc=2
		cat "$c.ok" >> "$WORK/e.new.ok" 2>/dev/null
		cat "$c.rej" >> "$WORK/e.new.rej" 2>/dev/null
	done
	[ $rc = 2 ] && { cat "$WORK"/e.c.[0-9][0-9][0-9].log 2>/dev/null | tail -n 15 > "$WORK/check.log"; return 2; }
	touch "$WORK/e.new.ok" "$WORK/e.new.rej"
	cat "$WORK/e.cached.ok" "$WORK/e.new.ok" | sort | cut -d'|' -f2- > "$okf"
	awk -F'|' '{ print $2 "|" $5 "|" $4 }' "$WORK/e.new.rej" >> "$rejf"
	{
		cat "$cache"
		cut -d'|' -f2- "$WORK/e.new.ok" | awk -F'|' '{ print "ok|" $2 "|" $4 }'
		awk -F'|' '$5 !~ /not accessible/ { print "rej|" $3 "|" $4 "|" $5 }' "$WORK/e.new.rej"
	} > "$cache.new" && mv -f "$cache.new" "$cache"
	for c in "$CACHE"/engine.*; do
		[ "$c" = "$cache" ] || rm -f "$c"
	done
	return 0
}

check_split()
{
	local f=$1 tag=$2 n h why
	if check_entries "$f" "$tag"; then
		cat "$f" >> "$3"
		return 0
	fi
	grep -q 'RESULT: FAIL \(install\|config\|tmpdir\)' "$WORK/e.c.$tag.log" && return 2
	n=$( grep -c . "$f" )
	if [ "$n" -le 1 ]; then
		why="nfqws2: $( grep -iE 'error|not exist|not accessible|invalid|bad |unknown|cannot|failed|exit code' "$WORK/e.c.$tag.log" | head -n 1 | tr -d '|' | cut -c1-160 )"
		awk -F'|' -v W="$why" '{ print $1 "|" $6 "|" $3 "|" $5 "|" W }' "$f" >> "$4"
		return 0
	fi
	h=$(( n / 2 ))
	head -n $h "$f" > "$f.a"; tail -n +$(( h + 1 )) "$f" > "$f.b"
	check_split "$f.a" "$tag" "$3" "$4" || return 2
	check_split "$f.b" "$tag" "$3" "$4" || return 2
	rm -f "$f.a" "$f.b"
	return 0
}

check_entries()
{
	awk -F'|' -v VF="$VOICE_FILTERS" -v VTF="$VTLS_FILTERS" '{ printf "%s%s %s\n", (NR > 1 ? "--new " : ""), ($3 == "quic" ? "--filter-udp=443 --filter-l7=quic" : ($3 == "voice" ? VF : ($3 == "vtls" ? VTF : "--filter-tcp=443 --filter-l7=tls"))), $5 }' "$1" |
		decl_fix "$WORK/blobs" > "$WORK/e.c.$2.opt"
	nice -n 19 "$EXE_DIR/check-opt.sh" -c "$WORK/cfg" -t "$WORK/e.c.$2.opt" > "$WORK/e.c.$2.log" 2>&1
}

do_update()
{
	local urls u id d why sig rc total=0 failed=0 n lkey
	urls=$( configured_sources )
	mkdir -p "$WORK/blobs" "$CACHE" "$CATALOG_BLOBS" || return 1
	: > "$WORK/state"; : > "$WORK/ids"
	echo "### $(date '+%Y-%m-%d %H:%M:%S') strategy catalogs"
	LUA_FUNCS=$( lua_functions )
	LUA_ALL=$( lua_functions all )
	lkey=$( { echo "$LUA_FUNCS"; echo "$LUA_ALL"; ls "$ZAPRET_BASE/files/fake" 2>/dev/null; cat "$EXE_DIR/catalog.sh" "$EXE_DIR/comfunc.sh"; } | md5sum | cut -c1-32 )
	if [ -z "$LUA_FUNCS" ] || [ ! -x "$ZAPRET_BASE/nfq2/nfqws2" ]; then
		echo "ERROR: zapret2 (nfqws2 and its Lua files) is not installed: strategies cannot be checked"
		return 1
	fi
	n=0
	for u in $urls; do
		n=$((n + 1))
		total=$((total + 1))
		id=$( src_id "$u" )
		echo "$id" >> "$WORK/ids"
		d="$WORK/s$n"; mkdir -p "$d"
		if ! valid_src "$u"; then
			why="neither a known source nor an http(s) URL"
		else
			echo "... $u"
			sig=$( src_sig "$u" ); rc=$?
			if [ $rc = 2 ]; then
				why="GitHub cannot be reached (blocked or no connection)"
			elif [ -n "$sig" ] && [ -f "$CACHE/$id.ok" ] && [ "$( cat "$CACHE/$id.sig" 2>/dev/null )" = "$sig|$lkey" ] && blobs_here "$CACHE/$id.ok"; then
				echo "OK    $u: unchanged since the last download, $( wc -l < "$CACHE/$id.ok" ) pass the checks"
				echo "SRC=$id|ok|$( wc -l < "$CACHE/$id.ok" )|$u" >> "$WORK/state"
				continue
			else
				why=$( fetch_source "$u" "$d" )
			fi
		fi
		if [ -z "$why" ]; then
			strat_fix 4 < "$d/entries" > "$d/entries.f" && mv -f "$d/entries.f" "$d/entries"
			resolve_blobs "$d"
			lint "$d"
			echo "OK    $u: $( grep -c '^E|' "$d/entries" ) strategies, $( wc -l < "$d/ok" ) pass the checks, $( wc -l < "$d/rej" ) rejected, $( grep -c '|[@0]' "$d/blobmap" ) blobs"
			cmp -s "$d/ok" "$CACHE/$id.ok" || cp -f "$d/ok" "$CACHE/$id.ok"
			cmp -s "$d/rej" "$CACHE/$id.rej" || cp -f "$d/rej" "$CACHE/$id.rej"
			if [ -n "$sig" ]; then echo "$sig|$lkey" > "$CACHE/$id.sig"; else rm -f "$CACHE/$id.sig"; fi
			for f in "$WORK"/blobs/*.bin; do
				[ -f "$f" ] || continue
				cmp -s "$f" "$CATALOG_BLOBS/${f##*/}" || cp -f "$f" "$CATALOG_BLOBS/${f##*/}"
			done
			echo "SRC=$id|ok|$( wc -l < "$d/ok" )|$u" >> "$WORK/state"
			continue
		fi
		failed=$((failed + 1))
		if [ -s "$CACHE/$id.ok" ]; then
			echo "FAIL  $u: $why - the previous $( wc -l < "$CACHE/$id.ok" ) strategies are kept"
			echo "SRC=$id|kept: $why|$( wc -l < "$CACHE/$id.ok" )|$u" >> "$WORK/state"
		else
			echo "FAIL  $u: $why"
			echo "SRC=$id|$why|0|$u" >> "$WORK/state"
		fi
	done
	for f in "$CACHE"/*.ok "$CACHE"/*.rej "$CACHE"/*.sig; do
		[ -f "$f" ] || continue
		n=${f##*/}; n=${n%.*}
		grep -qx "$n" "$WORK/ids" || rm -f "$f"
	done

	: > "$WORK/merged"; : > "$WORK/rej.all"
	n=0
	while read -r id; do
		n=$((n + 1))
		[ -f "$CACHE/$id.ok" ] && awk -v S=$n '{ printf "%s|%04d|%06d\n", $0, S, NR }' "$CACHE/$id.ok" >> "$WORK/merged"
		[ -f "$CACHE/$id.rej" ] && cat "$CACHE/$id.rej" >> "$WORK/rej.all"
	done < "$WORK/ids"
	awk -F'|' '{ printf "%s %s %s\t%s\n", $6, $7, $8, $0 }' "$WORK/merged" | sort | cut -f2- |
		awk -F'|' -v P="$PLUGIN_CATALOG" '
			BEGIN { while ((getline l < P) > 0) { split(l, f, "|"); if (l !~ /^[[:blank:]]*#/) have[f[1] "|" f[3]] = 1 } }
			{ k = $2 "|" $4; if (k in have) { dup++; next } have[k] = 1; print $1 "|" $2 "|" $3 "|" $4 "|" $5 }
			END { print dup + 0 > "/dev/stderr" }' > "$WORK/lint.ok" 2> "$WORK/dups"

	echo "checking $( wc -l < "$WORK/lint.ok" ) strategies with nfqws2 ..."
	for f in "$CATALOG_BLOBS"/ext_*.bin; do
		[ -f "$f" ] && [ ! -f "$WORK/blobs/${f##*/}" ] && cp -f "$f" "$WORK/blobs/"
	done
	engine_check "$WORK/lint.ok" "$WORK/engine.ok" "$WORK/engine.rej"
	case $? in
		0) ;;
		*) echo "ERROR: nfqws2 cannot be started for the check (see below), the catalog is left as it was"
		   sed 's/^/  /' "$WORK/check.log" | tail -n 15
		   return 1 ;;
	esac
	cat "$WORK/engine.rej" >> "$WORK/rej.all"
	sed 's/^A|//' "$WORK/engine.ok" > "$WORK/out"

	if [ "$total" = 0 ]; then
		echo "no source configured"
		rm -f "$OUT" "$REJ"
	else
		if cmp -s "$WORK/out" "$OUT"; then
			echo "catalog unchanged"
		else
			cp -f "$WORK/out" "$OUT.new" && mv -f "$OUT.new" "$OUT"
			zap_log "strategy catalogs: $( wc -l < "$OUT" ) strategies from $(( total - failed ))/$total sources"
		fi
		cmp -s "$WORK/rej.all" "$REJ" || { cp -f "$WORK/rej.all" "$REJ.new" && mv -f "$REJ.new" "$REJ"; }
	fi
	{ cat "$OUT" "$ZAPRET_CONFIG" /etc/zapret2-luci/history/*.conf /etc/zapret2-luci/saved/*.conf 2>/dev/null
	  uci -q get $ZAPRET_CFG_SEC.NFQWS2_OPT; } | grep -oE 'ext_[A-Za-z0-9_]+' | sort -u > "$WORK/blobrefs"
	for f in "$CATALOG_BLOBS"/ext_*.bin; do
		[ -f "$f" ] || continue
		n=${f##*/}; n=${n%.bin}
		grep -qx "$n" "$WORK/blobrefs" || rm -f "$f"
	done

	echo "TLS: $( grep -c '^tls|' "$WORK/out" ), QUIC: $( grep -c '^quic|' "$WORK/out" ), Discord voice: $( grep -c '^voice|' "$WORK/out" ), Discord voice TLS: $( grep -c '^vtls|' "$WORK/out" ) strategies offered; $( wc -l < "$WORK/rej.all" ) rejected, $( cat "$WORK/dups" ) duplicates dropped"
	if [ -s "$WORK/rej.all" ]; then
		echo "rejected because of:"
		cut -d'|' -f2 "$WORK/rej.all" | sed 's/:.*//' | sort | uniq -c | sort -rn | sed 's/^ */  /'
	fi
	{
		echo "LAST=$(date '+%Y-%m-%d %H:%M:%S')"
		echo "TLS=$( grep -c '^tls|' "$WORK/out" )"
		echo "QUIC=$( grep -c '^quic|' "$WORK/out" )"
		echo "VOICE=$( grep -c '^voice|' "$WORK/out" )"
		echo "VTLS=$( grep -c '^vtls|' "$WORK/out" )"
		echo "REJECTED=$( wc -l < "$WORK/rej.all" )"
		echo "DUPLICATES=$( cat "$WORK/dups" )"
		echo "SOURCES=$total"
		echo "FAILED=$failed"
		cat "$WORK/state"
		cut -d'|' -f2 "$WORK/rej.all" | sed 's/:.*//' | sort | uniq -c | sort -rn |
			awk '{ c = $1; sub(/^ *[0-9]+ /, ""); print "WHY=" c "|" $0 }'
	} > "$STATE.new" && mv -f "$STATE.new" "$STATE"
	[ "$failed" = 0 ]
}

case "$1" in
	update)
		if [ -f $LOCK ] && kill -0 "$( cat $LOCK 2>/dev/null )" 2>/dev/null; then
			echo "ERROR: an update is already running"
			exit 3
		fi
		if at_running; then
			echo "ERROR: autotune is running, update the catalogs after it"
			exit 3
		fi
		echo $$ > $LOCK
		[ "$2" = force ] && rm -f "$CACHE"/*.sig
		do_update
		rc=$?
		rm -rf "$WORK" $LOCK
		exit $rc
		;;
	install-snapshot)
		rm -f /tmp/zapret2.d/catalog-snapshot.txt
		[ -s "$CATALOG_SNAPSHOT" ] && [ -s "$OUT" ] || exit 0
		sd=$( gunzip -c "$CATALOG_SNAPSHOT" 2>/dev/null | head -n 1 | sed -n 's/^# snapshot \([0-9-]*\).*/\1/p' | tr -d - )
		ld=$( sed -n 's/^LAST=\([0-9-]*\).*/\1/p' "$STATE" 2>/dev/null | tr -d - )
		if [ -n "$sd" ] && [ "${ld:-0}" -le "$sd" ]; then
			rm -f "$OUT" "$REJ" "$STATE"
			echo "the downloaded catalog (${ld:-unknown}) is replaced by the package snapshot ($sd)"
		fi
		exit 0
		;;
	status)
		echo "FILE=$OUT"
		echo "REJECTED_FILE=$REJ"
		if [ -s "$OUT" ]; then
			echo "IN_USE=downloaded"
		elif [ -s "$CATALOG_SNAPSHOT" ]; then
			echo "IN_USE=snapshot"
			s=$( ext_catalog )
			echo "SNAPSHOT_INFO=$( sed -n 's/^# snapshot //p' "$s" | head -n 1 )"
			echo "SNAPSHOT_TLS=$( grep -c '^tls|' "$s" )"
			echo "SNAPSHOT_QUIC=$( grep -c '^quic|' "$s" )"
			echo "SNAPSHOT_VOICE=$( grep -c '^voice|' "$s" )"
			echo "SNAPSHOT_VTLS=$( grep -c '^vtls|' "$s" )"
		else
			echo "IN_USE=none"
		fi
		echo "AUTOUPDATE=$( uci -q get $ZAPRET_CFG_SEC.CATALOG_ENABLE || echo 0 )"
		s=$( cron_uci CATALOG schedule )
		echo "SCHEDULE=${s:-30 4 * * 1}"
		[ -f "$STATE" ] && cat "$STATE"
		exit 0
		;;
	sources)
		en=" $( configured_sources | tr '\n' ' ' ) "
		registry | while IFS='|' read -r id title repo ref spec; do
			case "$en" in *" $id "*) e=1 ;; *) e=0 ;; esac
			echo "$id|$title|$repo|$ref|$e"
		done
		for u in $( configured_sources | grep -vx user ); do
			registry | awk -F'|' -v I="$u" '$1 == I { f = 1 } END { exit !f }' || echo "$u|$u|||1"
		done
		exit 0
		;;
	set)
		[ $# -ge 3 ] || { echo "usage: catalog.sh set <autoupdate 0|1> <cron schedule> <source...>"; exit 2; }
		case "$2" in 0|1) ;; *) echo "ERROR: autoupdate must be 0 or 1"; exit 2 ;; esac
		echo "$3" | grep -qE '^[0-9*/,-]+( [0-9*/,-]+){4}$' || { echo "ERROR: bad cron schedule: $3"; exit 2; }
		en=$2; sch=$3; shift 3
		for u in "$@"; do valid_src "$u" || { echo "ERROR: neither a known source nor an http(s) URL: $u"; exit 2; }; done
		uci -q delete $ZAPRET_CFG_SEC.CATALOG_SRC
		[ $# = 0 ] && uci set $ZAPRET_CFG_SEC.CATALOG_SRC=none
		for u in "$@"; do uci add_list $ZAPRET_CFG_SEC.CATALOG_SRC="$u"; done
		uci set $ZAPRET_CFG_SEC.CATALOG_ENABLE="$en"
		uci -q delete $ZAPRET_CFG_SEC.CATALOG_CRONTAB
		uci set $ZAPRET_CFG_SEC.CATALOG_SCHEDULE="$sch"
		uci commit $ZAPRET_CFG_NAME
		apply_cron_task_catalog
		echo "saved"
		exit 0
		;;
	*)
		echo "usage: catalog.sh update | status | sources | set <autoupdate> <schedule> <source...>"
		exit 2
		;;
esac
