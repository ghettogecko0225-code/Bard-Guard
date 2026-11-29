#!/usr/bin/env python3
"""Run the full step-5 matrix and save results.json (see chain_sim.py)."""
import json, math, os, sys
from concurrent.futures import ThreadPoolExecutor
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import chain_sim as c

LFAC = 0.65   # coil tuning factor found by sweep at 250 MHz / 10 fF (best pour ~0.6-0.7)

def coil_L(freq, cl, share_frac=0.25):
    ts = share_frac * (0.5 / freq)
    return LFAC * (ts / math.pi) ** 2 / (c.NPAIR * cl / 2)

jobs = []
for cl in (10e-15, 100e-15):
    for f in (250e6, 100e6, 50e6):
        jobs.append(("v1", f, dict(cl=cl)))
        jobs.append(("v2", f, dict(cl=cl)))
        jobs.append(("v3", f, dict(cl=cl)))
        jobs.append(("v4", f, dict(cl=cl, L=coil_L(f, cl), Q=10.0)))
        jobs.append(("v5", f, dict(cl=cl)))
for q in (5.0, 30.0):
    jobs.append(("v4", 250e6, dict(cl=10e-15, L=coil_L(250e6, 10e-15), Q=q)))

def one(j):
    v, f, kw = j
    r = c.run(v, f, **kw)
    print(r["tag"], round(r["E_pair_fJ"], 3), flush=True)
    return r

with ThreadPoolExecutor(2) as ex:
    res = list(ex.map(one, jobs))
json.dump(res, open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "results.json"), "w"), indent=1)
print("SWEEP DONE")
