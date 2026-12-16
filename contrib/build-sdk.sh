#!/bin/sh

set -e

PKG_NAME=luci-app-zapret2
PKG_DIR=$(cd "$(dirname "$0")/.." && pwd)
WORK_DIR=${WORK_DIR:-$PKG_DIR/.sdk}
OUT_DIR=${OUT_DIR:-$PKG_DIR/dist}
PKG_FORMAT=${PKG_FORMAT:-apk}

SDK_URL=${SDK_URL:-https://downloads.openwrt.org/releases/25.12.5/targets/mediatek/filogic/openwrt-sdk-25.12.5-mediatek-filogic_gcc-14.3.0_musl.Linux-x86_64.tar.zst}

SDK_TAR=${SDK_URL##*/}
SDK_NAME=${SDK_TAR%.tar.*}

mkdir -p "$WORK_DIR" "$OUT_DIR"
cd "$WORK_DIR"

if [ ! -d "$SDK_NAME" ]; then
	if [ ! -f "$SDK_TAR" ]; then
		echo ">>> downloading $SDK_TAR"
		curl -fL --progress-bar "$SDK_URL" -o "$SDK_TAR.part"
		mv "$SDK_TAR.part" "$SDK_TAR"
	fi
	echo ">>> extracting $SDK_TAR"
	case "$SDK_TAR" in
		*.zst) tar --zstd -xf "$SDK_TAR" ;;
		*.xz)  tar -xJf "$SDK_TAR" ;;
		*)     tar -xf "$SDK_TAR" ;;
	esac
fi

SDK=$WORK_DIR/$SDK_NAME
cd "$SDK"

echo ">>> preparing feeds"
GIT_CONFIG_COUNT=1 \
GIT_CONFIG_KEY_0=safe.directory \
GIT_CONFIG_VALUE_0="$SDK/feeds/*" \
	./scripts/feeds update -a >/dev/null
GIT_CONFIG_COUNT=1 \
GIT_CONFIG_KEY_0=safe.directory \
GIT_CONFIG_VALUE_0="$SDK/feeds/*" \
	./scripts/feeds install luci-base stunnel >/dev/null

PKGS="luci-app-zapret2:.:.,tools,bundle luci-app-zapret2-lite:lite:. luci-app-zapret2-tools:tools:tools"
for spec in $PKGS; do
	name=${spec%%:*}; rest=${spec#*:}; mkd=$PKG_DIR/${rest%%:*}; trees=${rest#*:}
	echo ">>> staging $name"
	rm -rf "package/$name"
	mkdir -p "package/$name"
	python3 "$PKG_DIR/contrib/build-ipk.py" --render-makefile "$mkd/Makefile" > "package/$name/Makefile"
	[ -z "$PKG_RELEASE_AS" ] || sed -i "s/^PKG_RELEASE:=.*/PKG_RELEASE:=$PKG_RELEASE_AS/" "package/$name/Makefile"
	for t in $(echo "$trees" | tr ',' ' '); do
		for item in htdocs root po luasrc; do
			[ -e "$PKG_DIR/$t/$item" ] || continue
			mkdir -p "package/$name/$item"
			cp -r "$PKG_DIR/$t/$item/." "package/$name/$item/"
		done
	done
	find "package/$name/htdocs" "package/$name/root" -type f -exec chmod 644 {} + 2>/dev/null || true
	find "package/$name/htdocs" "package/$name/root" -type d -exec chmod 755 {} + 2>/dev/null || true
	chmod 755 "package/$name/root/usr/libexec/zapret2-luci/"*.sh 2>/dev/null || true
	chmod 755 "package/$name/root/etc/uci-defaults/"* 2>/dev/null || true
	chmod 755 "package/$name/root/etc/init.d/"* 2>/dev/null || true
done

build_one()
{
	fmt=$1
	echo ">>> building $fmt"
	rm -f .config
	for spec in $PKGS; do echo "CONFIG_PACKAGE_${spec%%:*}=m"; done > .config
	echo "# CONFIG_ALL is not set" >> .config
	echo "# CONFIG_ALL_KMODS is not set" >> .config
	if [ "$fmt" = "ipk" ]; then
		echo "# CONFIG_USE_APK is not set" >> .config
	else
		echo "CONFIG_USE_APK=y" >> .config
	fi
	make defconfig >/dev/null
	find bin -name "$PKG_NAME[-_]*" -delete 2>/dev/null || true
	for spec in $PKGS; do
		name=${spec%%:*}
		make "package/$name/clean" >/dev/null 2>&1 || true
		make "package/$name/compile" -j"$(nproc)" V=s || return 1
	done
	if ! find bin -name "$PKG_NAME[-_]*.$fmt" | grep -q .; then
		echo "!!! no .$fmt produced by this SDK."
		[ "$fmt" = ipk ] && cat <<-EOT
			    OpenWrt 25.12 and later build .apk only. For an .ipk either use an
			    SDK of 23.05.x, or run contrib/build-ipk.py, which assembles it
			    directly and needs no toolchain.
		EOT
		return 1
	fi
	find bin -name "$PKG_NAME[-_]*.$fmt" -exec cp -v {} "$OUT_DIR/" \;
}

case "$PKG_FORMAT" in
	both) build_one ipk; build_one apk ;;
	*)    build_one "$PKG_FORMAT" ;;
esac

echo
echo ">>> artefacts in $OUT_DIR:"
ls -la "$OUT_DIR"
