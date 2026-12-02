#!/usr/bin/env python3
"""Removes whole-line comments from the code of the packages (shell, Makefile, Lua, ucode, JavaScript).

Kept: a first line starting with #!, "#!/bin/sh" lines (install scripts in Makefiles), the "# call BuildPackage"
signature line OpenWrt's package scan looks for, here-document bodies, lines
inside double-quoted strings, comments after code on the same line, everything under contrib/. A line starting with #
inside a multi-line single-quoted string (an awk or sed program) is that program's comment and goes too; --report
lists those. Runs of blank lines left behind shrink to one.
    python3 contrib/strip-comments.py [--check] [--report]
"""
import io, os, re, sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
TREES = ['root', 'tools/root', 'htdocs', 'tools/htdocs', 'lite', 'bundle']
EXTRA = ['Makefile', 'tools/Makefile', 'lite/Makefile']
HEREDOC = re.compile(r"(?<!<)<<(-?)\s*(['\"]?)([A-Za-z_][A-Za-z0-9_]*)\2")


def kind(path):
    p = path.replace('\\', '/')
    n = os.path.basename(p)
    if n == 'Makefile':
        return 'sh'
    ext = os.path.splitext(n)[1]
    if ext in ('.sh', '.custom'):
        return 'sh'
    if ext == '.lua':
        return 'lua'
    if ext in ('.js', '.uc'):
        return 'js'
    if any(d in p for d in ('/init.d/', '/uci-defaults/', '/hotplug.d/')):
        return 'sh'
    try:
        with open(path, 'rb') as f:
            first = f.read(64).split(b'\n', 1)[0]
    except OSError:
        return None
    return 'sh' if first.startswith(b'#!') and b'sh' in first else None


def scan(line, state):
    """Shell quoting state after the line: None, "'" or '"'; a # starting a word outside quotes ends the scan."""
    i, n = 0, len(line)
    prev = ' '
    while i < n:
        c = line[i]
        if state == "'":
            if c == "'":
                state = None
        elif state == '"':
            if c == '\\':
                i += 1
            elif c == '"':
                state = None
        else:
            if c == '\\':
                i += 1
            elif c == "'":
                state = "'"
            elif c == '"':
                state = '"'
            elif c == '#' and prev in ' \t;|&(':
                break
        prev = c
        i += 1
    return state


def strip_sh(lines, rel, report):
    out, here, state = [], None, None
    for i, l in enumerate(lines):
        if here:
            out.append(l)
            if (l.lstrip('\t') if here[0] else l).rstrip('\r\n') == here[1]:
                here = None
            continue
        s = l.lstrip()
        if s.startswith('#') and state != '"' and not s.startswith('#!') and 'call BuildPackage' not in s:
            if state == "'" and report is not None:
                report.append('%s:%d: %s' % (rel, i + 1, l.rstrip()))
            continue
        out.append(l)
        before = state
        state = scan(l, state)
        if before is None:
            m = HEREDOC.search(l)
            if m:
                here = (m.group(1) == '-', m.group(3))
    return out


LUA_COMMENT = re.compile(r'^\s*--(\s|$|-)')


def strip_lua(lines, rel, report):
    out, block = [], False
    for l in lines:
        s = l.lstrip()
        if block:
            if ']]' in s:
                block = False
            continue
        if s.startswith('--[['):
            block = ']]' not in s[4:]
            continue
        if LUA_COMMENT.match(l):
            continue
        out.append(l)
    return out


def strip_js(lines, rel, report):
    out, block = [], False
    for l in lines:
        s = l.strip()
        if block:
            if '*/' in s:
                block = False
                rest = l[l.index('*/') + 2:]
                if rest.strip():
                    out.append(rest)
            continue
        if s.startswith('//'):
            continue
        if s.startswith('/*'):
            if '*/' in s:
                rest = l[l.index('*/') + 2:]
                if rest.strip():
                    out.append(l[:len(l) - len(l.lstrip())] + rest.lstrip())
                continue
            block = True
            continue
        out.append(l)
    return out


def squeeze(lines):
    out = []
    for l in lines:
        if l.strip() == '' and out and out[-1].strip() == '':
            continue
        out.append(l)
    while out and out[0].strip() == '':
        out.pop(0)
    return out


def files():
    for t in TREES:
        for d, _, ns in os.walk(os.path.join(ROOT, t)):
            for n in ns:
                yield os.path.join(d, n)
    for e in EXTRA:
        p = os.path.join(ROOT, e)
        if os.path.isfile(p):
            yield p


def main():
    check = '--check' in sys.argv
    report = [] if '--report' in sys.argv else None
    total = 0
    for p in sorted(set(os.path.normpath(x) for x in files())):
        k = kind(p)
        if not k:
            continue
        rel = os.path.relpath(p, ROOT)
        with io.open(p, encoding='utf-8', newline='') as f:
            lines = f.read().splitlines(True)
        new = squeeze({'sh': strip_sh, 'lua': strip_lua, 'js': strip_js}[k](lines, rel, report))
        if new != lines:
            total += len(lines) - len(new)
            print('%5d  %s' % (len(lines) - len(new), rel))
            if not check:
                with io.open(p, 'w', encoding='utf-8', newline='') as f:
                    f.write(''.join(new))
    print('lines removed: %d' % total)
    if report:
        print('--- inside single-quoted programs:')
        print('\n'.join(report))


main()
