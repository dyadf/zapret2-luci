#!/usr/bin/env python3
"""Packs the archived catalogs of youtubediscord/zapret (the repository was
removed from GitHub) into tools/root/usr/share/zapret2-luci/sources/youtubediscord.tar.gz,
the local source "youtubediscord" of catalog.sh.

    python3 contrib/pack-youtubediscord.py <dir with the archived copy>

<dir> holds the copy in its original layout:
    core/direct_preset_core/catalogs/winws2/*.txt     single techniques (INI)
    preset_zapret2/advanced_strategies/*.txt          strategy catalogs (INI)
    preset_zapret2/basic_strategies/*.txt
    preset_zapret2/builtin_presets/*.txt              full winws2 presets
and ../bin/*.bin next to it (the blob files the presets declare).

Only what catalog.sh reads is kept: section headers, "label =" lines and the
option lines of the INI files, the option lines of the presets; names,
descriptions, authors and comments are dropped. The archive is reproducible
(sorted, fixed mtime)."""
import gzip, io, os, sys, tarfile

src = os.path.abspath(sys.argv[1])
out = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'tools', 'root', 'usr', 'share',
                   'zapret2-luci', 'sources', 'youtubediscord.tar.gz')
MAP = [
    ('core/direct_preset_core/catalogs/winws2', 'winws2', 'ini'),
    ('preset_zapret2/advanced_strategies', 'strategies/advanced', 'ini'),
    ('preset_zapret2/basic_strategies', 'strategies/basic', 'ini'),
    ('preset_zapret2/builtin_presets', 'presets', 'preset'),
]


def clean(text, kind):
    keep = []
    for line in text.replace('\r', '').split('\n'):
        t = line.strip()
        if t.startswith('--') or (kind == 'ini' and (t.startswith('[') or t.startswith('label'))):
            keep.append(t)
        elif kind == 'ini' and t == '' and keep and keep[-1] != '':
            keep.append('')
    return ('\n'.join(keep).strip('\n') + '\n').encode()


files = {}
for d, dst, kind in MAP:
    for fn in sorted(os.listdir(os.path.join(src, d))):
        if not fn.endswith('.txt') or fn.startswith('_'):
            continue
        with open(os.path.join(src, d, fn), encoding='utf-8', errors='replace') as fh:
            files[dst + '/' + fn] = clean(fh.read(), kind)
bindir = os.path.join(src, '..', 'bin')
for fn in sorted(os.listdir(bindir)):
    if fn.endswith('.bin'):
        with open(os.path.join(bindir, fn), 'rb') as fh:
            files['bin/' + fn] = fh.read()

buf = io.BytesIO()
with tarfile.open(fileobj=buf, mode='w', format=tarfile.USTAR_FORMAT) as tar:
    for name in sorted(files):
        ti = tarfile.TarInfo(name)
        ti.size = len(files[name]); ti.mtime = 1760486400; ti.mode = 0o644
        tar.addfile(ti, io.BytesIO(files[name]))
os.makedirs(os.path.dirname(out), exist_ok=True)
with open(out, 'wb') as fh:
    with gzip.GzipFile(fileobj=fh, mode='wb', mtime=0, compresslevel=9) as gz:
        gz.write(buf.getvalue())
print('%s: %d files, %d bytes' % (os.path.normpath(out), len(files), os.path.getsize(out)))
