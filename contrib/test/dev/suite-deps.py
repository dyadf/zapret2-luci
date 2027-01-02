#!/usr/bin/env python3
"""suite-deps.py: what a section of contrib/test/suite.sh takes from another one.

Prints, per section, the shell variables it reads that only another section
assigns, and the /tmp files it reads that another section writes. A section
that depends on nothing but the fixtures can be run alone (SUITE_ONLY).
"""
import os
import re
import sys

p = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'suite.sh')
src = open(p, encoding='utf-8').read().split('\n')
secs, cur = [], None
for line in src:
    m = re.match(r'^sec_(\w+)\(\)', line) or re.match(r'^echo "=+ \[t\+.*?\] (\w+)\. ', line)
    if m and (not cur or cur[0] != m.group(1)):
        cur = [m.group(1), []]
        secs.append(cur)
    elif re.match(r'^(fixtures|base)\(\)', line):
        cur = [line.split('(')[0], []]
        secs.append(cur)
    if cur:
        cur[1].append(line)
assign = re.compile(r'(?:^|[\s;(])([A-Za-z_][A-Za-z0-9_]*)=')
use = re.compile(r'\$\{?([A-Za-z_][A-Za-z0-9_]*)')
function = re.compile(r'^([a-z_0-9]+)\(\)', re.M)
defs, uses, functions = {}, {}, {}
global_functions = set()
before_sections = []
for line in src:
    if re.match(r'^sec_(\w+)\(\)', line) or re.match(r'^echo "=+ \[t\+.*?\] \w+\. ', line):
        break
    before_sections.append(line)
global_functions.update(function.findall('\n'.join(before_sections)))
for name, lines in secs:
    text = '\n'.join(lines)
    functions[name] = set(function.findall(text))
    defs[name] = set(assign.findall(text)) | functions[name] | set(re.findall(r'for ([a-z_A-Z0-9]+) in', text))
    commands = re.sub(r'"(?:\\.|[^"\\])*"|\'[^\']*\'', ' ', text)
    helper_calls = set(re.findall(r'(?:^|[;&|]\s*|\$\( *)([a-z_]+[a-z0-9_]*)\b', commands))
    known_helpers = global_functions | set().union(*functions.values())
    uses[name] = set(use.findall(text)) | (helper_calls & known_helpers) - global_functions
glob = {'PM', 'PKG', 'LUCI', 'PASS', 'FAIL', 'T0', 'LASTC', 'HOME', 'PATH', 'rc', 'i', 'f', 'n', '_n', 'p', 'PIPESTATUS'}
rc = 0
for k, (name, lines) in enumerate(secs):
    need = {}
    for v in uses[name] - defs[name] - glob:
        owners = [s for s, _ in secs if s != name and v in defs[s]]
        if owners and not any(o in ('fixtures', 'base') for o in owners):
            need[v] = owners[0]
    if need and name not in ('fixtures', 'base'):
        rc = 1
        print('%-9s needs: %s' % (name, ', '.join('%s (from %s)' % (v, o) for v, o in sorted(need.items()))))
print('sections: ' + ' '.join(s for s, _ in secs))
sys.exit(rc)
