#!/bin/bash
cd "$(dirname "$0")/.." || exit 1
P2L=${PO2LMO:-$(ls /root/sdk/*/staging_dir/hostpkg/bin/po2lmo /root/sdk/staging_dir/hostpkg/bin/po2lmo 2>/dev/null | head -n 1)}
[ -x "$P2L" ] || { echo "no po2lmo (the OpenWrt SDK with luci-base built)"; exit 1; }
python3 contrib/i18n-extract.py check | tail -n 1 || exit 1
mkdir -p root/usr/lib/lua/luci/i18n
"$P2L" contrib/i18n/zapret2.ru.po root/usr/lib/lua/luci/i18n/zapret2.ru.lmo || exit 1
ls -la root/usr/lib/lua/luci/i18n/zapret2.ru.lmo | awk '{ print $5, $9 }'
