#!/usr/bin/env python3
"""
Build an OpenWrt .ipk for luci-app-zapret2 without a buildroot.

The package is PKG_ARCH "all" and contains nothing but data files, so the
artefact the OpenWrt build system would produce can be assembled directly:
an outer gzipped tar holding ./debian-binary, ./data.tar.gz and
./control.tar.gz, exactly as luci.mk emits it.

    python3 contrib/build-ipk.py [-o OUTDIR]

Use the SDK (see contrib/build-sdk.sh) when you also need the .apk variant:
that format is apk-tools' own binary container and cannot be assembled here.
"""

import argparse
import gzip
import io
import os
import re
import tarfile
import time

PKG_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

EXEC_PATHS = (
    '/usr/libexec/zapret2-luci/',
    '/etc/uci-defaults/',
)

GENERIC_POSTINST = """#!/bin/sh
[ "${IPKG_NO_SCRIPT}" = "1" ] && exit 0
[ -s ${IPKG_INSTROOT}/lib/functions.sh ] || exit 0
. ${IPKG_INSTROOT}/lib/functions.sh
default_postinst $0 $@
"""

GENERIC_PRERM = """#!/bin/sh
[ -s ${IPKG_INSTROOT}/lib/functions.sh ] || exit 0
. ${IPKG_INSTROOT}/lib/functions.sh
default_prerm $0 $@
"""


def read_makefile_vars(path):
    """Pull the few variables the control file needs out of the Makefile."""
    txt = open(path, encoding='utf-8').read()
    out = {}
    for key in ('PKG_NAME', 'PKG_VERSION', 'PKG_RELEASE', 'PKG_LICENSE',
                'LUCI_TITLE', 'LUCI_DEPENDS', 'LUCI_EXTRA_DEPENDS', 'LUCI_PKGARCH', 'PKG_PROVIDES'):
        m = re.search(r'^%s:=(.*)$' % key, txt, re.M)
        if m:
            out[key] = m.group(1).strip()
    if os.environ.get('PKG_RELEASE_AS'):
        out['PKG_RELEASE'] = os.environ['PKG_RELEASE_AS']
    return out


def render_makefile(path):
    v = read_makefile_vars(path)
    mode = {'luci-app-zapret2': 'full', 'luci-app-zapret2-lite': 'lite',
            'luci-app-zapret2-tools': 'tools'}[v['PKG_NAME']]
    def hook(name):
        with open(os.path.join(PKG_ROOT, 'contrib', name + '.in'), encoding='utf-8') as f:
            return (f.read().rstrip().replace('@MODE@', mode)
                    .replace('@MARKER@', 'build-tools.txt' if mode == 'tools' else 'build.txt')
                    .replace('@RELEASE@', v['PKG_RELEASE']).replace('$', '$$'))
    pre = 'define Package/$(PKG_NAME)/preinst\n' + hook('preinst') + '\nendef'
    with open(path, encoding='utf-8') as f:
        return f.read().replace('# @PREINST@', pre).replace('# @VERIFY@', hook('postinst'))


def extract_block(path, name):
    """Return the body of a `define Package/$(PKG_NAME)/<name>` block."""
    txt = render_makefile(path)
    m = re.search(r'^define Package/\$\(PKG_NAME\)/%s\n(.*?)^endef' % name,
                  txt, re.M | re.S)
    if not m:
        return None
    body = m.group(1)
    return body.replace('$$', '$')


def extra_depends(extra):
    """LUCI_EXTRA_DEPENDS "foo (>=5), bar (>=1)" -> ['foo (>= 5)', 'bar (>= 1)']:
    run-time dependencies with the version constraint luci.mk demands."""
    out = []
    for tok in extra.split(','):
        m = re.match(r'^\s*(\S+)\s*(?:\(\s*([<>=]+)\s*(\S+?)\s*\))?\s*$', tok)
        if m and m.group(1):
            out.append('%s (%s %s)' % (m.group(1), m.group(2), m.group(3)) if m.group(2) else m.group(1))
    return out


def depends_list(luci_depends):
    """+foo +bar -> ['libc', 'foo', 'bar'] (libc is added by the build system)."""
    deps = ['libc']
    for tok in luci_depends.split():
        tok = tok.strip()
        if tok.startswith('+'):
            tok = tok[1:]
        if tok and tok not in deps:
            deps.append(tok)
    return deps


def collect_files(pkg_dir):
    """[(archive_name, source_path)] for the data archive.

    htdocs/ is installed to /www, root/ to /, matching luci.mk.
    """
    files = []
    for src_dir, prefix in (('htdocs', 'www'), ('root', '')):
        base = os.path.join(pkg_dir, src_dir)
        if not os.path.isdir(base):
            continue
        for dirpath, dirnames, filenames in os.walk(base):
            dirnames.sort()
            for fn in sorted(filenames):
                full = os.path.join(dirpath, fn)
                rel = os.path.relpath(full, base).replace(os.sep, '/')
                name = ('%s/%s' % (prefix, rel)) if prefix else rel
                files.append((name, full))
    return sorted(files)


def add_tree(tar, files, mtime):
    """Add files plus every parent directory, in the order tar(1) would."""
    seen = set()

    def add_dir(path):
        if path in seen:
            return
        if path:
            add_dir(path.rsplit('/', 1)[0] if '/' in path else '')
        ti = tarfile.TarInfo('./' + path + '/' if path else './')
        ti.type = tarfile.DIRTYPE
        ti.mode = 0o755
        ti.mtime = mtime
        ti.uid = ti.gid = 0
        ti.uname = ti.gname = ''
        tar.addfile(ti)
        seen.add(path)

    add_dir('')
    for name, src in files:
        add_dir(name.rsplit('/', 1)[0] if '/' in name else '')
        data = open(src, 'rb').read()
        target = '/' + name
        under_exec = any(target.startswith(p) for p in EXEC_PATHS)
        executable = (under_exec and name.endswith('.sh')) or target.startswith('/etc/uci-defaults/') or target.startswith('/etc/init.d/')
        if executable or name.endswith('.sh') or target.startswith('/etc/init.d/'):
            data = data.replace(b'\r\n', b'\n')
        ti = tarfile.TarInfo('./' + name)
        ti.size = len(data)
        ti.mode = 0o755 if executable else 0o644
        ti.mtime = mtime
        ti.uid = ti.gid = 0
        ti.uname = ti.gname = ''
        tar.addfile(ti, io.BytesIO(data))


def make_tar_gz(fill, mtime):
    """Run `fill(tar)` and return the gzipped tar as bytes."""
    raw = io.BytesIO()
    with tarfile.open(fileobj=raw, mode='w', format=tarfile.GNU_FORMAT) as tar:
        fill(tar)
    buf = io.BytesIO()
    with gzip.GzipFile(fileobj=buf, mode='wb', compresslevel=9, mtime=mtime) as gz:
        gz.write(raw.getvalue())
    return buf.getvalue()


def installed_size(files):
    """du-style size: every file rounded up to a 4 KiB block."""
    total = 0
    for _, src in files:
        sz = os.path.getsize(src)
        total += ((sz + 4095) // 4096) * 4096
    return total


PKG_DIRS = [(PKG_ROOT, [PKG_ROOT, os.path.join(PKG_ROOT, 'tools'), os.path.join(PKG_ROOT, 'bundle')]),
            (os.path.join(PKG_ROOT, 'lite'), [PKG_ROOT]),
            (os.path.join(PKG_ROOT, 'tools'), [os.path.join(PKG_ROOT, 'tools')])]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('-o', '--outdir', default=os.path.join(PKG_ROOT, 'dist'))
    ap.add_argument('--render-makefile')
    args = ap.parse_args()
    if args.render_makefile:
        print(render_makefile(args.render_makefile), end='')
        return
    for d, trees in PKG_DIRS:
        if os.path.isfile(os.path.join(d, 'Makefile')):
            build(d, trees, args.outdir)


def build(pkg_dir, trees, outdir):
    mk = os.path.join(pkg_dir, 'Makefile')
    v = read_makefile_vars(mk)
    name = v['PKG_NAME']
    version = '%s-r%s' % (v['PKG_VERSION'], v['PKG_RELEASE'])
    arch = v.get('LUCI_PKGARCH', 'all')
    mtime = int(os.environ.get('SOURCE_DATE_EPOCH', time.time()))

    files = sorted(f for t in trees for f in collect_files(t))
    if len(set(n for n, _ in files)) != len(files):
        raise SystemExit('the file trees of %s overlap' % name)
    if not files:
        raise SystemExit('no files found under htdocs/ or root/ of %s' % pkg_dir)

    control = (
        'Package: {name}\n'
        'Version: {version}\n'
        'Depends: {depends}\n'
        '{provides}'
        'Source: feeds/luci/applications/{name}\n'
        'SourceName: {name}\n'
        'License: {lic}\n'
        'Section: luci\n'
        'SourceDateEpoch: {epoch}\n'
        'URL: https://github.com/openwrt/luci\n'
        'Maintainer: OpenWrt LuCI community\n'
        'Architecture: {arch}\n'
        'Installed-Size: {size}\n'
        'Description:  {title}\n'
    ).format(name=name, version=version,
             depends=', '.join(depends_list(v.get('LUCI_DEPENDS', '')) + extra_depends(v.get('LUCI_EXTRA_DEPENDS', ''))),
             provides=('Provides: %s\n' % ', '.join(v['PKG_PROVIDES'].split())) if v.get('PKG_PROVIDES') else '',
             lic=v.get('PKG_LICENSE', 'MIT'), epoch=mtime, arch=arch,
             size=installed_size(files), title=v.get('LUCI_TITLE', name))

    ctrl_files = [('control', control.encode(), 0o644),
                  ('postinst', GENERIC_POSTINST.encode(), 0o755),
                  ('prerm', GENERIC_PRERM.encode(), 0o755)]
    for blockname, fname in (('preinst', 'preinst'), ('postinst', 'postinst-pkg'), ('prerm', 'prerm-pkg')):
        body = extract_block(mk, blockname)
        if body:
            ctrl_files.append((fname, body.encode(), 0o755))

    def fill_control(tar):
        ti = tarfile.TarInfo('./')
        ti.type = tarfile.DIRTYPE
        ti.mode = 0o755
        ti.mtime = mtime
        ti.uid = ti.gid = 0
        ti.uname = ti.gname = ''
        tar.addfile(ti)
        for fname, data, mode in ctrl_files:
            ti = tarfile.TarInfo('./' + fname)
            ti.size = len(data)
            ti.mode = mode
            ti.mtime = mtime
            ti.uid = ti.gid = 0
            ti.uname = ti.gname = ''
            tar.addfile(ti, io.BytesIO(data))

    data_gz = make_tar_gz(lambda t: add_tree(t, files, mtime), mtime)
    ctrl_gz = make_tar_gz(fill_control, mtime)

    def fill_outer(tar):
        for fname, blob in (('debian-binary', b'2.0\n'),
                            ('data.tar.gz', data_gz),
                            ('control.tar.gz', ctrl_gz)):
            ti = tarfile.TarInfo('./' + fname)
            ti.size = len(blob)
            ti.mode = 0o644
            ti.mtime = mtime
            ti.uid = ti.gid = 0
            ti.uname = ti.gname = ''
            tar.addfile(ti, io.BytesIO(blob))

    os.makedirs(outdir, exist_ok=True)
    out = os.path.join(outdir, '%s_%s_%s.ipk' % (name, version, arch))
    with open(out, 'wb') as fh:
        fh.write(make_tar_gz(fill_outer, mtime))

    print('%s  (%d bytes, %d files)' % (out, os.path.getsize(out), len(files)))


if __name__ == '__main__':
    main()
