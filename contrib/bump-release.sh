#!/bin/sh
HERE=$(cd "$(dirname "$0")/.." && pwd)
[ -n "$1" ] || { echo "usage: $0 <release> [version]"; exit 1; }
for mk in "$HERE/Makefile" "$HERE/lite/Makefile" "$HERE/tools/Makefile"; do
	sed -i "s/^PKG_RELEASE:=.*/PKG_RELEASE:=$1/" "$mk"
	[ -n "$2" ] && sed -i "s/^PKG_VERSION:=.*/PKG_VERSION:=$2/" "$mk"
	grep -H '^PKG_VERSION\|^PKG_RELEASE' "$mk"
done
echo "$1" > "$HERE/htdocs/luci-static/resources/view/zapret2/build.txt"
echo "$1" > "$HERE/tools/htdocs/luci-static/resources/view/zapret2/build-tools.txt"
