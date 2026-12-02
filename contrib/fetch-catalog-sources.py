#!/usr/bin/env python3
"""Copies the files catalog.sh reads from the strategy sources (see registry()
in root/usr/libexec/zapret2-luci/catalog.sh) into contrib/test/cache/repos/<repo>/,
same paths, for the offline mirror (contrib/test/mirror.py /ghapi /ghraw) and for
contrib/make-catalog-snapshot.sh. A file whose git blob hash equals the one in the
tree is kept (the size alone missed edits that kept the length); a file the
source no longer has is removed."""
import hashlib, json, os, re, urllib.parse, urllib.request

BASE = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'test', 'cache', 'repos')
SRC = [
    ('necronicle/z2k', 'z2k-enhanced', [r'^strats_new2\.txt$', r'^quic_strats\.ini$', r'^files/S99zapret2\.new$', r'^files/fake/.*\.bin$']),
    ('nfqws/nfqws2-keenetic', 'master', [r'^etc/nfqws2/nfqws2\.conf$', r'^etc/nfqws2/blobs/.*\.bin$']),
    ('rcd27/blockcheckw', 'main', [r'^strategies/tls13\.txt$']),
    ('klaymm/nfqws2-router', 'main', [r'^nfqws2\.conf$', r'^strategies/[^/]*\.conf$', r'^flowseal/blobs/.*\.bin$', r'^LICENSE$', r'^flowseal/LICENSE\.txt$']),
    ('kinlay0/zapret2-discord-youtube-strats', 'main', [r'^[^/]*\.bat$', r'^bin/.*\.bin$', r'^lua/blobs\.lua$', r'^LICENSE$']),
]


def git_sha(fn):
    data = open(fn, 'rb').read()
    return hashlib.sha1(b'blob ' + str(len(data)).encode() + bytes(1) + data).hexdigest()


def get(url):
    with urllib.request.urlopen(urllib.request.Request(url, headers={'User-Agent': 'x'}), timeout=60) as r:
        return r.read()


for repo, ref, pats in SRC:
    tree = json.loads(get('https://api.github.com/repos/%s/git/trees/%s?recursive=1' % (repo, ref)))
    dest = os.path.join(BASE, repo.split('/')[1])
    n = new = 0
    keep = set()
    for e in tree['tree']:
        if e['type'] != 'blob' or not any(re.search(p, e['path']) for p in pats):
            continue
        fn = os.path.join(dest, *e['path'].split('/'))
        keep.add(os.path.normcase(os.path.abspath(fn)))
        n += 1
        if os.path.exists(fn) and git_sha(fn) == e['sha']:
            continue
        os.makedirs(os.path.dirname(fn), exist_ok=True)
        data = get('https://raw.githubusercontent.com/%s/%s/%s' % (repo, ref, urllib.parse.quote(e['path'])))
        open(fn, 'wb').write(data)
        new += 1
    gone = 0
    for root, dirs, files in os.walk(dest):
        for f in files:
            fn = os.path.join(root, f)
            rel = os.path.relpath(fn, dest).replace(os.sep, '/')
            if any(re.search(p, rel) for p in pats) and os.path.normcase(os.path.abspath(fn)) not in keep:
                os.remove(fn)
                gone += 1
    print(repo, n, 'files,', new, 'new or changed,', gone, 'removed')
