#!/usr/bin/env python3
"""The translatable strings of luci-app-zapret2.

  i18n-extract.py list            numbered msgids (tab separated), for translating
  i18n-extract.py po <ru.txt>...  contrib/i18n/zapret2.ru.po from "N|translation" lines
                                  (N = number of "list"; missing ones stay empty)
  i18n-extract.py check           msgids of the views that the .po lacks

Strings are the _('...') calls of the views (adjacent literals joined with +
are one string, as in LuCI's own scanner) and the menu titles.
"""
import glob
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PO = os.path.join(ROOT, 'contrib', 'i18n', 'zapret2.ru.po')


def js_string(src, i):
    """Parse a JS string literal starting at src[i]; returns (value, next index)."""
    q = src[i]
    out = []
    i += 1
    while i < len(src):
        c = src[i]
        if c == '\\':
            n = src[i + 1]
            out.append({'n': '\n', 't': '\t', 'r': '\r'}.get(n, n))
            i += 2
            continue
        if c == q:
            return ''.join(out), i + 1
        out.append(c)
        i += 1
    raise ValueError('unterminated string')


def scan(src):
    res = []
    for m in re.finditer(r'(?<![A-Za-z0-9_$.])_\(\s*', src):
        i = m.end()
        parts = []
        while i < len(src) and src[i] in '\'"':
            v, i = js_string(src, i)
            parts.append(v)
            j = i
            while j < len(src) and src[j] in ' \t\r\n':
                j += 1
            if j < len(src) and src[j] == '+':
                j += 1
                while j < len(src) and src[j] in ' \t\r\n':
                    j += 1
                if j < len(src) and src[j] in '\'"':
                    i = j
                    continue
            break
        if parts:
            res.append(''.join(parts))
    return res


def msgids():
    seen, out = set(), []
    files = sorted(glob.glob(os.path.join(ROOT, 'htdocs', '**', '*.js'), recursive=True) +
                   glob.glob(os.path.join(ROOT, 'tools', 'htdocs', '**', '*.js'), recursive=True))
    for f in files:
        for s in scan(open(f, encoding='utf-8').read()):
            if s and s not in seen:
                seen.add(s)
                out.append(s)
    for f in sorted(glob.glob(os.path.join(ROOT, '**', 'menu.d', '*.json'), recursive=True)):
        def walk(o):
            if isinstance(o, dict):
                for k, v in o.items():
                    if k == 'title' and isinstance(v, str) and v not in seen:
                        seen.add(v)
                        out.append(v)
                    walk(v)
        walk(json.load(open(f, encoding='utf-8')))
    return out


def esc(s):
    return s.replace('\\', '\\\\').replace('"', '\\"').replace('\n', '\\n').replace('\t', '\\t')


def read_po(path):
    d, cur, key = {}, None, None
    if not os.path.exists(path):
        return d
    for line in open(path, encoding='utf-8'):
        line = line.rstrip('\n')
        m = re.match(r'^(msgid|msgstr) "(.*)"$', line)
        if m:
            key = m.group(1)
            val = json.loads('"' + m.group(2) + '"')
            if key == 'msgid':
                cur = val
            else:
                d[cur] = val
    return d


def main():
    ids = msgids()
    cmd = sys.argv[1] if len(sys.argv) > 1 else 'list'
    if cmd == 'list':
        for n, s in enumerate(ids, 1):
            sys.stdout.buffer.write(('%d\t%s\n' % (n, s.replace('\n', '\\n'))).encode('utf-8'))
    elif cmd == 'po':
        tr = read_po(PO)
        for f in sys.argv[2:]:
            for line in open(f, encoding='utf-8'):
                line = line.rstrip('\r\n')
                m = re.match(r'^(\d+)\|(.*)$', line)
                if m and int(m.group(1)) <= len(ids):
                    tr[ids[int(m.group(1)) - 1]] = m.group(2).replace('\\n', '\n')
        for x in ids:
            if not tr.get(x) and re.fullmatch(r'[A-Za-z0-9_ ./-]+', x) and (x.upper() == x or x in ('Zapret2', 'Blockcheck', 'AutoHostList')):
                tr[x] = x
        os.makedirs(os.path.dirname(PO), exist_ok=True)
        with open(PO, 'w', encoding='utf-8', newline='\n') as o:
            o.write('msgid ""\nmsgstr ""\n"Content-Type: text/plain; charset=UTF-8\\n"\n"Language: ru\\n"\n'
                    '"Plural-Forms: nplurals=3; plural=(n%10==1 && n%100!=11 ? 0 : n%10>=2 && n%10<=4 && (n%100<10 || n%100>=20) ? 1 : 2);\\n"\n\n')
            for s in ids:
                o.write('msgid "%s"\nmsgstr "%s"\n\n' % (esc(s), esc(tr.get(s, ''))))
        missing = [s for s in ids if not tr.get(s)]
        print('%d strings, %d translated, %d missing' % (len(ids), len(ids) - len(missing), len(missing)))
    elif cmd == 'check':
        tr = read_po(PO)
        missing = [s for s in ids if not tr.get(s)]
        for s in missing:
            print('MISSING: ' + s[:100])
        bad = 0
        for s in ids:
            t = tr.get(s)
            if t and sorted(re.findall(r'%[sd]', s)) != sorted(re.findall(r'%[sd]', t)):
                print('PLACEHOLDERS: ' + s[:100])
                bad += 1
        print('%d strings, %d missing, %d with wrong placeholders' % (len(ids), len(missing), bad))
        sys.exit(1 if missing or bad else 0)


main()
