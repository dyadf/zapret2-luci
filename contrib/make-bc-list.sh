#!/bin/bash
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
PKG=$(cd "$HERE/.." && pwd)
DIR=${CHROOT:-/root/owrt-test/25.12.5}
OUT=$PKG/tools/root/usr/share/zapret2-luci
[ "$(id -u)" = 0 ] || { echo "must run as root (chroot)"; exit 1; }
[ -x "$DIR/opt/zapret2/blockcheck2.sh" ] || { echo "no zapret2 in $DIR: run contrib/test/run-openwrt-tests.sh 25.12.5 apk first"; exit 1; }
. "$PKG/contrib/test/chroot-lib.sh"
if ! mountpoint -q "$DIR/dev/pts"; then umount_all "$DIR" || exit 1; mount_root "$DIR"; fi
mkdir -p "$DIR/tmp/lock" "$DIR/tmp/run" "$DIR/usr/libexec/zapret2-luci"
cp "$PKG"/root/usr/libexec/zapret2-luci/*.sh "$PKG"/tools/root/usr/libexec/zapret2-luci/*.sh "$DIR/usr/libexec/zapret2-luci/"
chmod 755 "$DIR"/usr/libexec/zapret2-luci/*.sh
chroot "$DIR" /bin/sh -c '. /usr/libexec/zapret2-luci/comfunc.sh; bc_list_make /tmp/bc-list && bc_list_stamp > /tmp/bc-list.stamp'
st=$(cat "$DIR/tmp/bc-list.stamp")
gzip -9nc "$DIR/tmp/bc-list" > "$OUT/bc-list.$st.gz"
echo "bc-list.$st.gz: $(grep -c '^tls|' "$DIR/tmp/bc-list") TLS, $(grep -c '^quic|' "$DIR/tmp/bc-list") QUIC, $(du -k "$OUT/bc-list.$st.gz" | cut -f1) KB"
