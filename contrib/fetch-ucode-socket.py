#!/usr/bin/env python3
import hashlib, io, json, os, re, shutil, sys, tempfile, urllib.request

BASE = 'https://downloads.openwrt.org/releases/'
SERIES = {'24.10': 'ipk', '25.12': 'apk'}
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'tools', 'root', 'usr', 'share', 'zapret2-luci', 'ucode-socket')
for k in ('HTTPS_PROXY', 'HTTP_PROXY', 'https_proxy', 'http_proxy', 'ALL_PROXY', 'all_proxy'):
    os.environ.pop(k, None)
OP = urllib.request.build_opener(urllib.request.ProxyHandler({}))

def get(url):
    with OP.open(url, timeout=60) as r:
        return r.read()

def newest(series):
    html = get(BASE).decode()
    vs = sorted({v for v in re.findall(r'href="(%s\.[0-9]+)/' % re.escape(series), html)}, key=lambda v: [int(x) for x in v.split('.')])
    if not vs:
        sys.exit('no release of ' + series)
    return vs[-1]

def archs(rel):
    html = get(BASE + rel + '/packages/').decode()
    return sorted(set(re.findall(r'href="([a-z0-9][a-z0-9_-]*)/"', html)))

def ipk_entry(index, name):
    for st in index.split('\n\n'):
        f = dict(re.findall(r'^([A-Za-z0-9-]+): (.*)$', st, re.M))
        if f.get('Package') == name:
            return f['Filename'], f.get('SHA256sum', ''), f['Version']
    return None

def main():
    tmp = tempfile.mkdtemp(prefix='ucs-')
    sums = []
    try:
        for series, ext in SERIES.items():
            rel = newest(series)
            got, ver = {}, None
            for arch in archs(rel):
                d = BASE + rel + '/packages/' + arch + '/base/'
                if ext == 'ipk':
                    e = ipk_entry(get(d + 'Packages').decode(), 'ucode-mod-socket')
                    if not e:
                        print('  %s %s: no ucode-mod-socket' % (rel, arch)); continue
                    fn, want, v = e
                else:
                    idx = json.loads(get(d + 'index.json'))
                    v = idx.get('packages', idx).get('ucode-mod-socket')
                    if not v:
                        print('  %s %s: no ucode-mod-socket' % (rel, arch)); continue
                    fn, want = 'ucode-mod-socket-%s.apk' % v, ''
                if ver and v != ver:
                    sys.exit('%s: %s has %s, the others %s' % (rel, arch, v, ver))
                ver = v
                data = get(d + urllib.request.quote(fn))
                h = hashlib.sha256(data).hexdigest()
                if want and h != want:
                    sys.exit('%s %s: sha256 %s, the index says %s' % (rel, arch, h, want))
                if ext == 'apk' and data[:4] != b'ADBd':
                    sys.exit('%s %s: not an apk package' % (rel, arch))
                if ext == 'ipk' and data[:2] != b'\x1f\x8b':
                    sys.exit('%s %s: not an ipk package' % (rel, arch))
                p = os.path.join(tmp, series)
                os.makedirs(p, exist_ok=True)
                with open(os.path.join(p, arch + '.' + ext), 'wb') as f:
                    f.write(data)
                got[arch] = h
            if not got:
                sys.exit('no package for ' + series)
            with open(os.path.join(tmp, series, 'VERSION'), 'w', newline='\n') as f:
                f.write('%s %s\n' % (rel, ver))
            sums += ['%s  %s/%s.%s' % (got[a], series, a, ext) for a in sorted(got)]
            print('%s: %s, %d archs, ucode-mod-socket %s' % (series, rel, len(got), ver))
        with open(os.path.join(tmp, 'SHA256SUMS'), 'w', newline='\n') as f:
            f.write('\n'.join(sums) + '\n')
        if os.path.isdir(OUT):
            shutil.rmtree(OUT)
        shutil.copytree(tmp, OUT)
        size = sum(os.path.getsize(os.path.join(r, n)) for r, _, ns in os.walk(OUT) for n in ns)
        print('-> %s (%d bytes)' % (os.path.normpath(OUT), size))
    finally:
        shutil.rmtree(tmp, ignore_errors=True)

main()
