#!/bin/sh
HERE=$(cd "$(dirname "$0")/.." && pwd)
KEY=${1:-$ZAPRET2_RELEASE_KEY}
USIGN=${USIGN:-$(command -v usign || ls ${WORK_DIR:-/root/sdk}/*/staging_dir/host/bin/usign 2>/dev/null | head -n 1)}
[ -f "$KEY" ] && [ -x "$USIGN" ] || { echo "usage: sign-release.sh <secret key>   (needs usign; the key never goes into the repository)"; exit 1; }
cd "$HERE/dist" || exit 1
rm -f sha256sums sha256sums.sig
sha256sum luci-app-zapret2* > sha256sums || exit 1
"$USIGN" -S -m sha256sums -s "$KEY" -x sha256sums.sig || exit 1
"$USIGN" -V -q -m sha256sums -x sha256sums.sig -p "$HERE/root/usr/libexec/zapret2-luci/release.pub" || { echo "the signature does not verify with the key the package ships"; exit 1; }
echo "signed: $(wc -l < sha256sums) files"
