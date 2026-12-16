#!/bin/bash
set -euo pipefail
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
for side in old new; do
    release=$2
    if [ "$side" = new ]; then release=$3; fi
    tar xOzf "$release"/luci-app-zapret2-tools_*_all.ipk ./data.tar.gz | tar xOzf - ./usr/share/zapret2-luci/tgws.uc > "$work/$side.uc"
    cp "$release/relay-linux-amd64" "$work/$side"
    chmod 700 "$work/$side"
done
for i in 1 2 3; do
    for side in old new; do
        TG_CLIENT="$work/$side.uc" bash contrib/test/relay-tls.sh "$1" "$work/$side" > "$work/$side.$i" || { cat "$work/$side.$i"; exit 1; }
    done
done
python3 - "$work" <<'PY'
import sys, statistics, pathlib
base = pathlib.Path(sys.argv[1])
for metric in ('elapsed_ms', 'peak_kib'):
    def median(side):
        values = [int(line.split()[1]) for i in range(1,4)
                  for line in (base / f'{side}.{i}').read_text().splitlines() if line.startswith(metric+' ')]
        assert len(values)==3 and min(values)>0
        return statistics.median(values)
    a, b = median('old'), median('new')
    print(f'{metric}: {a} -> {b} ({(b/a-1):+.1%})')
PY
