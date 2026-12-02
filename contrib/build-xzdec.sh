#!/bin/bash
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
OUT=$HERE/../tools/root/usr/share/zapret2-luci/xzdec
TAG=v2024-12-30
SUM=ee12fa8c49c9c0ef4a144af4234d2530d786c1ce14247a7d5fc92a946628977d
W=${XZDEC_WORK:-/root/xzsrc}
ZIG=$(command -v zig0.15 || command -v zig) || { echo "apt install zig0.15"; exit 1; }

mkdir -p "$W"
cd "$W"
[ -s xze-$TAG.tar.gz ] || curl -fsL -o xze-$TAG.tar.gz https://github.com/tukaani-project/xz-embedded/archive/refs/tags/$TAG.tar.gz
[ "$(sha256sum xze-$TAG.tar.gz | cut -d' ' -f1)" = $SUM ] || { echo "sha256 of xz-embedded $TAG does not match"; exit 1; }
rm -rf src && mkdir src && tar -xzf xze-$TAG.tar.gz -C src --strip-components=1
S=src
SRC="$S/userspace/xzminidec.c $S/linux/lib/xz/xz_crc32.c $S/linux/lib/xz/xz_crc64.c $S/linux/lib/xz/xz_dec_stream.c $S/linux/lib/xz/xz_dec_lzma2.c $S/linux/lib/xz/xz_dec_bcj.c"
DEF="-DXZ_USE_CRC64 -DXZ_DEC_ANY_CHECK -DXZ_DEC_CONCATENATED -DXZ_DEC_X86 -DXZ_DEC_ARM -DXZ_DEC_ARMTHUMB -DXZ_DEC_ARM64 -DXZ_DEC_RISCV -DXZ_DEC_POWERPC -DXZ_DEC_SPARC"

TARGETS='aarch64|aarch64-linux-musl||qemu-aarch64
arm|arm-linux-musleabi|-mcpu=arm926ej_s|qemu-arm
x86_64|x86_64-linux-musl|-mcpu=x86_64|
x86|x86-linux-musl|-mcpu=i586|qemu-i386
mips64el|mips64el-linux-muslabi64|-mcpu=mips64|qemu-mips64el
mips64|mips64-linux-muslabi64|-mcpu=mips64|qemu-mips64
mipsel|mipsel-linux-musleabi|-mcpu=mips32 -msoft-float|qemu-mipsel
mips|mips-linux-musleabi|-mcpu=mips32 -msoft-float|qemu-mips
powerpc|powerpc-linux-musleabi|-mcpu=ppc|qemu-ppc
riscv64|riscv64-linux-musl||qemu-riscv64
loongarch64|loongarch64-linux-musl||qemu-loongarch64'

head -c 3000000 /dev/urandom | base64 > t.data
mkdir -p tdir && cp t.data tdir/
tar -cf t.tar tdir
xz -9 -k -c --check=crc64 t.tar > t.tar.xz
xz -6 -c --check=sha256 t.tar > t.sha.tar.xz

rm -rf "$OUT"; mkdir -p "$OUT"
: > "$OUT/order"
echo "$TARGETS" | while IFS='|' read -r name tgt cpu q; do
	$ZIG cc -target $tgt $cpu -Os -static -s -ffunction-sections -fdata-sections -Wl,--gc-sections \
		-I$S/linux/include/linux -I$S/userspace $DEF -o "$OUT/xzdec.$name" $SRC
	run=""
	[ -n "$q" ] && run=$q
	if [ -n "$q" ] && ! command -v $q >/dev/null; then
		echo "$name: built, NOT checked ($q missing: apt install qemu-user)"
	else
		$run "$OUT/xzdec.$name" < t.tar.xz | cmp -s - t.tar || { echo "$name: unpacks WRONG"; exit 1; }
		$run "$OUT/xzdec.$name" < t.sha.tar.xz | cmp -s - t.tar || { echo "$name: unpacks the SHA-256 one WRONG"; exit 1; }
		echo "$name: $(stat -c %s "$OUT/xzdec.$name") bytes, unpacks both test files"
	fi
	echo "$name" >> "$OUT/order"
done
printf 'xz ok\n' | xz -c --check=crc64 --lzma2=preset=0,dict=4KiB > "$OUT/test.xz"
cat > "$OUT/README" <<EOF
xzdec.<cpu>: XZ Embedded $TAG (https://github.com/tukaani-project/xz-embedded,
0BSD licence), userspace/xzminidec.c built statically with zig cc (musl):
stdin -> stdout, LZMA2 dictionary up to 64 MiB, CRC32/CRC64 (other checks
skipped), BCJ filters. Built by contrib/build-xzdec.sh. At install the first
one of "order" that unpacks test.xz goes to /opt/zapret2-luci/xzdec.
EOF
chmod 644 "$OUT"/*
ls -l "$OUT" | awk '{ s += $5 } END { print "total " s " bytes" }'
