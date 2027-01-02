#!/bin/bash
cd "$(dirname "$0")/../.." || exit 1
NOTEST=
[ "$1" = notest ] && { NOTEST=1; shift; }
rm -f dist/*
python3 contrib/build-ipk.py > /tmp/zapret2-ipk.log 2>&1 || { echo "ipk build failed"; tail -n 5 /tmp/zapret2-ipk.log; exit 1; }
WORK_DIR=${WORK_DIR:-/root/sdk} OUT_DIR=$PWD/dist PKG_FORMAT=apk bash contrib/build-sdk.sh > /tmp/zapret2-sdk.log 2>&1 ||
	{ echo "SDK build failed"; tail -n 5 /tmp/zapret2-sdk.log; exit 1; }
ls dist/
if bash contrib/test/compare-pkgs.sh > /tmp/zapret2-compare.log 2>&1; then
	grep -E 'FAIL|not in the apk|^compare' /tmp/zapret2-compare.log || true
else
	cat /tmp/zapret2-compare.log
	exit 1
fi
quick=0
python3 contrib/test/dev/suite-deps.py | grep -E ' [A-Z][A-Za-z0-9_]+ \(from [0-9]' && { echo "suite sections depend on each other (see above)"; quick=1; }
python3 contrib/i18n-extract.py check | tail -n 1 | grep -q ' 0 missing, 0 with' || { echo "untranslated strings: python contrib/i18n-extract.py check"; quick=1; }
sh contrib/test/dev/opt-new-check.sh > /tmp/zapret2-quick.log 2>&1 || { grep FAIL /tmp/zapret2-quick.log; quick=1; }
sh contrib/test/encrypted-dns.sh || quick=1
for d in root/usr/share/doc/luci-app-zapret2 tools/root/usr/share/doc/luci-app-zapret2-tools; do
	for f in LICENSE THIRD_PARTY_NOTICES.md; do cmp -s "$f" "$d/$f" || { echo "FAIL $d/$f differs from ./$f (copy it)"; quick=1; }; done
done
NODE=$(command -v node || command -v node.exe)
if [ -n "$NODE" ]; then
	for t in contrib/test/dev/*.js; do
		"$NODE" "$t" > /tmp/zapret2-quick.log 2>&1 || { echo "FAIL $t: $(tail -n 1 /tmp/zapret2-quick.log | cut -c1-200)"; quick=1; }
	done
else
	echo "no node here: run the contrib/test/dev/*.js checks on the Windows side"
fi
echo "quick checks: $( [ $quick = 0 ] && echo ok || echo FAILED )"
[ $quick = 0 ] || exit 1
[ -n "$NOTEST" ] && exit 0
NEXT=$(( $(sed -n 's/^PKG_RELEASE:=//p' Makefile) + 1 ))
rm -rf dist-next; mkdir -p dist-next
PKG_RELEASE_AS=$NEXT python3 contrib/build-ipk.py -o dist-next > /tmp/zapret2-ipk-next.log 2>&1 &&
	PKG_RELEASE_AS=$NEXT WORK_DIR=${WORK_DIR:-/root/sdk} OUT_DIR=$PWD/dist-next PKG_FORMAT=apk bash contrib/build-sdk.sh > /tmp/zapret2-sdk-next.log 2>&1 ||
	{ echo "the build of the next release (dist-next) failed"; tail -n 5 /tmp/zapret2-sdk-next.log; exit 1; }
[ "$(ls dist-next | wc -l)" = 6 ] || { echo "dist-next: 6 packages expected"; ls dist-next; exit 1; }
USIGN=$(ls ${WORK_DIR:-/root/sdk}/*/staging_dir/host/bin/usign 2>/dev/null | head -n 1)
rm -rf dist-sig; mkdir -p dist-sig
"$USIGN" -G -s dist-sig/test.sec -p dist-sig/test.pub -c "test key" || { echo "no usign in the SDK: the test releases cannot be signed"; exit 1; }
for d in dist dist-next; do
	v=$(ls $d | sed -n 's/^luci-app-zapret2-\([0-9][0-9.]*-r[0-9]*\)\.apk$/\1/p'); mkdir -p dist-sig/v$v
	( cd $d && sha256sum luci-app-zapret2* ) > dist-sig/v$v/sha256sums && "$USIGN" -S -m dist-sig/v$v/sha256sums -s dist-sig/test.sec -x dist-sig/v$v/sha256sums.sig || exit 1
done
LOG=${WORK:-/root/owrt-test}/suite-all.log
mkdir -p "$(dirname "$LOG")"
s=$(date +%s)
SUITE_ONLY="$*" bash contrib/test/run-openwrt-tests.sh > "$LOG" 2>&1
rc=$?
grep -E '\[FAIL\]|PASS=|############|\(sections:' "$LOG"
echo "TOTAL both $(( $(date +%s) - s ))s rc=$rc"
exit $rc
