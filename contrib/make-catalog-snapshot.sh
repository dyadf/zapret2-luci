#!/bin/bash
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
PKG=$(cd "$HERE/.." && pwd)
DIR=${CHROOT:-/root/owrt-test/25.12.5}
OUT=$PKG/tools/root/usr/share/zapret2-luci

[ "$(id -u)" = 0 ] || { echo "must run as root (chroot)"; exit 1; }
[ -x "$DIR/opt/zapret2/nfq2/nfqws2" ] || { echo "no zapret2 in $DIR: run contrib/test/run-openwrt-tests.sh 25.12.5 apk first"; exit 1; }

. "$PKG/contrib/test/chroot-lib.sh"
if ! mountpoint -q "$DIR/dev/pts"; then umount_all "$DIR" || exit 1; mount_root "$DIR"; fi
mkdir -p "$DIR/tmp/lock" "$DIR/tmp/run" "$DIR/tmp/state" "$DIR/usr/libexec/zapret2-luci" "$DIR/usr/share/zapret2-luci"
cp "$PKG"/root/usr/libexec/zapret2-luci/*.sh "$PKG"/tools/root/usr/libexec/zapret2-luci/*.sh "$DIR/usr/libexec/zapret2-luci/"
chmod 755 "$DIR"/usr/libexec/zapret2-luci/*.sh
cp "$PKG/tools/root/usr/share/zapret2-luci/strategies.txt" "$PKG/tools/root/usr/share/zapret2-luci/z2l.lua" "$DIR/usr/share/zapret2-luci/"
rm -rf "$DIR/usr/share/zapret2-luci/sources"; cp -r "$PKG/tools/root/usr/share/zapret2-luci/sources" "$DIR/usr/share/zapret2-luci/"
rm -rf "$DIR/usr/share/zapret2-luci/catalog-ext.txt.gz" "$DIR/usr/share/zapret2-luci/blobs" "$DIR/etc/zapret2-luci"

MIRROR_REPOS="$HERE/test/cache/repos" python3 "$HERE/test/mirror.py" "$HERE/test/cache" >/tmp/zapret2-mirror.log 2>&1 &
MPID=$!
trap 'kill $MPID 2>/dev/null; umount_all "$DIR" >/dev/null' EXIT
sleep 1
kill -0 "$MPID" || exit 1

chroot "$DIR" /bin/sh -c "uci -q delete zapret2.config.CATALOG_SRC; uci commit zapret2;
	. /usr/libexec/zapret2-luci/comfunc.sh;
	CATALOG_GH_API=http://127.0.0.1:8099/ghapi CATALOG_GH_RAW=http://127.0.0.1:8099/ghraw CATALOG_GH_GIT=http://127.0.0.1:8099/ghgit /usr/libexec/zapret2-luci/catalog.sh update force"

ver=$(cat "$DIR/opt/zapret2/.zapret2-version" 2>/dev/null || echo "?")
for f in "$DIR"/etc/zapret2-luci/catalog-src/engine.*; do
	[ -f "$f" ] && gzip -9nc "$f" > "$OUT/catalog-engine.${f##*.}.gz"
done
if [ "$ENGINE_ONLY" = 1 ]; then
	echo "engine cache: $( ls "$OUT"/catalog-engine.*.gz | sed 's/.*catalog-engine\.//' | tr '\n' ' ')"
	exit 0
fi
rm -rf "$OUT/blobs"; mkdir -p "$OUT/blobs"
cp "$DIR"/etc/zapret2-luci/blobs/ext_*.bin "$OUT/blobs/"
# Keep the existing filename on both case-sensitive and case-insensitive checkouts.
if [ -f "$DIR/etc/zapret2-luci/blobs/ext_ACTIVE_DISCORD.bin" ]; then
	cmp -s "$OUT/blobs/ext_ACTIVE_DISCORD.bin" "$OUT/blobs/ext_active_discord.bin" ||
		[ ! -e "$OUT/blobs/ext_active_discord.bin" ] || exit 1
	mv "$OUT/blobs/ext_ACTIVE_DISCORD.bin" "$OUT/blobs/.discord.tmp"
	mv "$OUT/blobs/.discord.tmp" "$OUT/blobs/ext_active_discord.bin"
fi
{
	echo "# snapshot $(date +%Y-%m-%d), checked with zapret2 $ver: z2k keenetic blockcheckw flowseal kinlay youtubediscord"
	sed 's/\<ext_ACTIVE_DISCORD\>/ext_active_discord/g' "$DIR/etc/zapret2-luci/catalog-ext.txt"
} | gzip -9n > "$OUT/catalog-ext.txt.gz"
echo "snapshot: $(zcat "$OUT/catalog-ext.txt.gz" | grep -c '^tls|') TLS, $(zcat "$OUT/catalog-ext.txt.gz" | grep -c '^quic|') QUIC, $(zcat "$OUT/catalog-ext.txt.gz" | grep -c '^voice|') Discord voice, $(ls "$OUT/blobs" | wc -l) blobs, $(du -k "$OUT/catalog-ext.txt.gz" | cut -f1) KB"
