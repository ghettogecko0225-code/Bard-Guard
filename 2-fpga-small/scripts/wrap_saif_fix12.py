#!/usr/bin/env python3
r"""Bard Guard SAIF fix12: put one extra top folder ("top") above WRAPPER so
Vivado lines the recording up with the real design (it treats the SAIF's first
INSTANCE as the design top itself). Names are not changed, except in the
"clean" copy, which also strips the \\NAME\<space> escape wrapper.
Usage: wrap_saif_fix12.py in.saif outprefix
Writes outprefix_W.saif (wrap only) and outprefix_WC.saif (wrap + clean).
Fails loud (exit 2) if the structure is not what we expect."""
import re, sys

ESC = re.compile(r'\\\\((?:\\[^ ]|[^\\\s()])+)\\ ')

def dd(line):
    s = re.sub(r'\\.', '', line)
    return s.count('(') - s.count(')')

src, pre = sys.argv[1], sys.argv[2]
lines = open(src).read().rstrip('\n').split('\n')
first = next((i for i, l in enumerate(lines) if re.match(r'^\s*\(INSTANCE\s', l)), None)
if first is None:
    print("WRAP_ERROR: no INSTANCE line"); sys.exit(2)
if not re.match(r'^\s*\(INSTANCE\s+WRAPPER\s*$', lines[first]):
    print("WRAP_ERROR: first INSTANCE is not WRAPPER:", lines[first].strip()); sys.exit(2)
if sum(dd(l) for l in lines[:first]) != 1:
    print("WRAP_ERROR: header depth not 1 before first INSTANCE"); sys.exit(2)
last = len(lines) - 1
while last > first and lines[last].strip() == '':
    last -= 1
if lines[last].strip() != ')':
    print("WRAP_ERROR: file does not end with the SAIFILE close paren"); sys.exit(2)
body = lines[first:last]
if sum(dd(l) for l in body) != 0:
    print("WRAP_ERROR: body unbalanced"); sys.exit(2)
wrapped = lines[:first] + ['   (INSTANCE top'] + body + ['   )', ')']
for tag, out in (("W", wrapped), ("WC", ESC.sub(lambda m: m.group(1), '\n'.join(wrapped)).split('\n'))):
    if sum(dd(l) for l in out) != 0:
        print(f"WRAP_ERROR: {tag} unbalanced"); sys.exit(2)
    open(f"{pre}_{tag}.saif", "w").write('\n'.join(out) + '\n')
    print(f"WRAP_OK {tag}: lines={len(out)} root=top/WRAPPER")
