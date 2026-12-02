#!/bin/bash
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
W=$(mktemp -d)
cat > "$W/curl" <<'EOS'
#!/bin/sh
[ "$1" = -V ] && { echo "curl 9.9.8 (x86_64-pc-linux-musl) libcurl/9.9.8 OpenSSL/4.0.0 ngtcp2/1.0 nghttp3/1.0"; echo "Features: alt-svc HTTP2 HTTP3 IPv6"; exit 0; }
exit 7
EOS
chmod 755 "$W/curl"
( cd "$W" && sha256sum curl > SHA256SUMS && tar --owner=0 --group=0 --mtime=2026-11-13 -cf - curl SHA256SUMS | xz -9 --check=crc64 -c > "$HERE/h3-xz.tar.xz" )
rm -rf "$W"
ls -l "$HERE/h3-xz.tar.xz"
