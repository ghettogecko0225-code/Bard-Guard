#!/usr/bin/env python3
"""Comment out every `encrypt ...` command (with backslash continuations) in an
AWS HDK encrypt TCL file, so CL sources are copied to src_post_enc_dir in plain
text. Bard Guard is open; AWS support has suggested this same edit for debug.
Fails loud (exit 2) if no encrypt command is found."""
import sys, re
p = sys.argv[1]
lines = open(p).read().split("\n")
out, n, cont = [], 0, False
for ln in lines:
    if cont or re.match(r"^\s*encrypt\s", ln):
        if not cont: n += 1
        out.append("# BARDGUARD-UNLOCKED: " + ln)
        cont = ln.rstrip().endswith("\\")
    else:
        out.append(ln)
if n == 0:
    print("PATCH_ENCRYPT_ERROR: no encrypt command found in", p); sys.exit(2)
open(p, "w").write("\n".join(out))
print(f"PATCH_ENCRYPT_OK: {n} encrypt command(s) commented out in {p}")
