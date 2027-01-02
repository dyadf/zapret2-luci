#!/bin/sh
set -eu
fetch=$(cd "$(dirname "$0")/.." && pwd)/download-sdk.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
export PATH="$tmp:$PATH"
cat > curl <<'MOCK'
#!/bin/sh
set -eu
echo "$*" >> calls
while [ "$1" != -o ]; do shift; done

case "$MODE:$(wc -l < calls)" in
	recover:1) printf partial > "$2"; exit 92 ;;
	resume:1) printf veri > "$2"; exit 28 ;;
	resume:2) printf fied >> "$2" ;;
	resume:*) exit 1 ;;
	recover:2|corrupt:*) exit 0 ;;
	*) printf verified > "$2" ;;
esac
MOCK
printf '#!/bin/sh\nexit 0\n' > sleep
chmod +x curl sleep
digest=$(printf verified | sha256sum | cut -d ' ' -f1)
printf stale > sdk
MODE=recover sh "$fetch" test sdk "$digest"
[ "$(cat sdk)" = verified ]
[ "$(wc -l < calls)" = 3 ]
[ "$(grep -c -- --http1.1 calls)" = 2 ]
sh "$fetch" test sdk "$digest"
[ "$(wc -l < calls)" = 3 ]
rm sdk calls
MODE=resume sh "$fetch" https://downloads.openwrt.org/releases/test sdk "$digest"
[ "$(cat sdk)" = verified ]
grep -q -- '-C - .*https://mirror.math.princeton.edu/pub/openwrt/releases/test' calls
rm sdk calls
if MODE=corrupt sh "$fetch" test sdk "$digest"; then exit 1; fi
[ "$(wc -l < calls)" = 3 ]
[ ! -e sdk ]
[ -z "$(find . -name 'sdk.part.*')" ]
if sh "$fetch" test sdk ''; then exit 1; fi
[ "$(wc -l < calls)" = 3 ]
echo 'SDK download recovery checks passed'
