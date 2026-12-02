#!/bin/bash
cd "$(dirname "$0")/.." || exit 1
echo "zapret2 in the chroot: $(cat ${CHROOT:-/root/owrt-test/25.12.5}/opt/zapret2/.zapret2-version 2>/dev/null)"
bash contrib/make-bc-list.sh 2>&1 | tail -n 1
ENGINE_ONLY=1 bash contrib/make-catalog-snapshot.sh 2>&1 | tail -n 1
ls -la tools/root/usr/share/zapret2-luci/*.gz | awk '{ print $5, $9 }'
