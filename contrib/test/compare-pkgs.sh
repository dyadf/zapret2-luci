#!/bin/bash
cd "$(dirname "$0")/../.." || exit 1
APK=${APK:-$(find "${WORK_DIR:-/root/sdk}" -path '*/staging_dir/host/bin/apk' -type f -executable -print -quit 2>/dev/null)}
DIST_DIR=${DIST_DIR:-dist}
DIST="$PWD/$DIST_DIR"
[ -x "$APK" ] || { echo "no apk tool of the SDK ($APK)"; exit 1; }
T=$(mktemp -d "${TMPDIR:-/tmp}/pkgcmp.XXXXXX")
trap 'rm -rf "$T"' EXIT
fail=0
bad() { echo "  [FAIL] $*"; fail=$((fail + 1)); }
ok() { echo "  [ OK ] $*"; }

names_apk=$(ls "$DIST"/*.apk 2>/dev/null | sed 's|.*/||; s/-[0-9][0-9.]*-r[0-9]*\.apk$//' | sort | tr '\n' ' ')
names_ipk=$(ls "$DIST"/*.ipk 2>/dev/null | sed 's|.*/||; s/_.*//' | sort -u | tr '\n' ' ')
echo "apk: $names_apk"
echo "ipk: $names_ipk"
[ -n "$names_apk" ] && [ "$names_apk" = "$names_ipk" ] && ok "the same package names" || bad "package names differ"

for n in $names_apk; do
	echo "== $n"
		a=$(ls "$DIST"/$n-[0-9]*.apk | tail -n 1); i=$(ls "$DIST"/${n}_*.ipk | tail -n 1)
	rm -rf "$T/a" "$T/i" "$T/x"; mkdir -p "$T/a" "$T/i" "$T/x"
	"$APK" extract --allow-untrusted --destination "$T/a" "$a" >/dev/null 2>&1 || { bad "cannot unpack $a"; continue; }
	tar -xzf "$i" -C "$T/x" && tar -xzf "$T/x/data.tar.gz" -C "$T/i" && mkdir -p "$T/x/c" && tar -xzf "$T/x/control.tar.gz" -C "$T/x/c" ||
		{ bad "cannot unpack $i"; continue; }
	"$APK" adbdump "$a" > "$T/adb" 2>/dev/null
	va=$(basename "$a" | sed "s/^$n-//; s/\.apk$//"); vi=$(sed -n 's/^Version: //p' "$T/x/c/control")
	[ "$va" = "$vi" ] && ok "version $va" || bad "version: apk $va, ipk $vi"
	rm -rf "$T/a/lib/apk"; rmdir "$T/a/lib" 2>/dev/null
	( cd "$T/a" && find . -type f | sort | xargs -r sha256sum ) > "$T/a.sum"
	( cd "$T/i" && find . -type f | sort | xargs -r sha256sum ) > "$T/i.sum"
	if diff "$T/a.sum" "$T/i.sum" > "$T/d"; then
		ok "$(wc -l < "$T/a.sum") files, the same contents"
	else
		bad "files differ:"; head -n 12 "$T/d" | sed 's/^/      /'
	fi
	( cd "$T/a" && find . -type f -printf '%m %p\n' | sort -k2 ) > "$T/a.mode"
	( cd "$T/i" && find . -type f -printf '%m %p\n' | sort -k2 ) > "$T/i.mode"
	if diff "$T/a.mode" "$T/i.mode" > "$T/d"; then
		ok "the same file modes"
	else
		bad "file modes differ:"; head -n 12 "$T/d" | sed 's/^/      /'
	fi
	da=$(awk '/^  depends:/ { f = 1; next } f && /^    - / { sub(/^    - /, ""); sub(/[<>=~].*/, ""); print; next } f { f = 0 }' "$T/adb" | sort -u | tr '\n' ' ')
	di=$(sed -n 's/^Depends: //p' "$T/x/c/control" | tr ',' '\n' | sed 's/^ *//; s/ .*//' | sort -u | tr '\n' ' ')
	[ "$da" = "$di" ] && ok "dependencies: $da" || bad "dependencies: apk [$da] ipk [$di]"
	pa=$(awk '/^  provides:/ { f = 1; next } f && /^    - / { sub(/^    - /, ""); sub(/[<>=~].*/, ""); print; next } f { f = 0 }' "$T/adb" | grep -v -- '-any$' | sort -u | tr '\n' ' ')
	pi=$(sed -n 's/^Provides: //p' "$T/x/c/control" | tr ',' '\n' | sed 's/^ *//; s/ .*//' | sort -u | tr '\n' ' ')
	[ "$pa" = "$pi" ] && ok "provides: ${pa:-none}" || bad "provides: apk [$pa] ipk [$pi]"
	for s in preinst postinst-pkg prerm-pkg; do
		[ -f "$T/x/c/$s" ] || continue
		miss=0
		while IFS= read -r l; do
			l=$(echo "$l" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
			[ -z "$l" ] && continue
			grep -qF -- "$l" "$T/adb" || { miss=$((miss + 1)); echo "      not in the apk: $l"; }
		done < "$T/x/c/$s"
		[ $miss = 0 ] && ok "$s: the same commands" || bad "$s: $miss lines differ"
	done
done
echo "compare: $fail difference(s)"
[ $fail = 0 ]
