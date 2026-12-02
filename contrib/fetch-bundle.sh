#!/bin/sh
set -e
HERE=$(cd "$(dirname "$0")/.." && pwd)
OUT="$HERE/bundle/root/usr/share/zapret2-luci/bundle"
API=https://api.github.com/repos/bol-van/zapret2/releases
if [ -n "$1" ]; then url="$API/tags/$1"; else url="$API/latest"; fi
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
curl -fsL -H "Accept: application/vnd.github+json" "$url" -o "$tmp/rel.json"
tag=$(sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p' "$tmp/rel.json" | head -n 1)
name="zapret2-$tag-openwrt-embedded.tar.gz"
digest=$(python3 -I -c "import json,sys;r=json.load(open(sys.argv[1]));print([a.get('digest','') for a in r['assets'] if a['name']==sys.argv[2]][0])" "$tmp/rel.json" "$name")
curl -fL --progress-bar "https://github.com/bol-van/zapret2/releases/download/$tag/$name" -o "$tmp/$name"
curl -fsL "https://github.com/bol-van/zapret2/releases/download/$tag/sha256sum.txt" -o "$tmp/sha256sum.txt"
sum=$(sha256sum "$tmp/$name" | cut -d' ' -f1)
[ "sha256:$sum" = "$digest" ] || { echo "SHA-256 mismatch: $sum, GitHub says $digest"; exit 1; }
mkdir -p "$OUT"
rm -f "$OUT"/zapret2-v*-openwrt-embedded.tar.gz "$OUT/sha256sum.txt"
cp "$tmp/$name" "$tmp/sha256sum.txt" "$OUT/"
echo "bundle: $name ($(wc -c < "$OUT/$name") bytes), sha256 $sum matches GitHub"
