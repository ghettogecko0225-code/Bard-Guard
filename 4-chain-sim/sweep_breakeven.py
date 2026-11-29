#!/usr/bin/env python3
"""Step 5b: find the break-even load for the chain idea.
Sweeps load per switch, clock, and how many pairs share one set of control drivers.
Writes results_breakeven_raw.json incrementally (one entry per finished sim)."""
import json, math, os, sys, threading
LOCK = threading.Lock()
from concurrent.futures import ThreadPoolExecutor
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import chain_sim as c

OUT = os.path.join(HERE, "results_breakeven_raw.json")
LFACS = (0.5, 0.75, 1.0, 1.3)
LOADS = (5, 10, 20, 30, 50, 75, 100, 150, 200, 300)   # fF


def coil_L(freq, cl, npair, lfac, share_frac=0.25):
    ts = share_frac * (0.5 / freq)
    return lfac * (ts / math.pi) ** 2 / (npair * cl / 2)


done = json.load(open(OUT)) if os.path.exists(OUT) else []
have = {d["key"] for d in done}


def job(v, f, cl_fF, npair, lfac=None):
    kw = dict(cl=cl_fF * 1e-15)
    if npair != 8:
        kw["npair"] = npair
    if v == "v4":
        kw.update(L=coil_L(f, cl_fF * 1e-15, npair, lfac), Q=10.0)
    key = f"{v}|{f/1e6:.0f}|{cl_fF}|{npair}|{lfac}"
    return key, v, f, cl_fF, npair, lfac, kw


def one(j):
    key, v, f, cl_fF, npair, lfac, kw = j
    if key in have:
        return
    r = c.run(v, f, **kw)
    r.update(key=key, load_fF=cl_fF, npair=npair, lfac=lfac, MHz=f / 1e6)
    with LOCK:
        done.append(r)
        json.dump(done, open(OUT + ".tmp", "w"), indent=1)
        os.replace(OUT + ".tmp", OUT)
    print(key, round(r["E_pair_fJ"], 3), flush=True)


def runall(jobs, n=2):
    with ThreadPoolExecutor(n) as ex:
        list(ex.map(one, jobs))


def best_lfac(f, cl_fF, npair=8):
    rs = [d for d in done if d["version"] == "v4" and d["MHz"] == f / 1e6 and d["load_fF"] == cl_fF and d["npair"] == npair]
    return min(rs, key=lambda d: d["E_pair_fJ"])["lfac"] if rs else 0.75


stage = sys.argv[1] if len(sys.argv) > 1 else "all"
# A: 8 pairs, 250 MHz, full load sweep
if stage in ("A", "all"):
    J = []
    for cl in LOADS:
        J += [job("v1", 250e6, cl, 8), job("v3", 250e6, cl, 8)] + [job("v4", 250e6, cl, 8, lf) for lf in LFACS]
    J += [job("v2", 250e6, cl, 8) for cl in (5, 50, 300)]
    runall(J)
    print("STAGE A DONE", flush=True)
# B: 8 pairs, 100 MHz
if stage in ("B", "all"):
    J = []
    for cl in (10, 30, 50, 100, 200):
        J += [job("v1", 100e6, cl, 8), job("v3", 100e6, cl, 8)] + [job("v4", 100e6, cl, 8, lf) for lf in (0.75, 1.0)]
    runall(J)
    print("STAGE B DONE", flush=True)
# C: 32 pairs share the control drivers, 250 MHz
if stage in ("C", "all"):
    J = []
    for cl in (5, 10, 20, 30, 50, 100):
        J += [job("v1", 250e6, cl, 32), job("v3", 250e6, cl, 32), job("v4", 250e6, cl, 32, best_lfac(250e6, cl))]
    runall(J)
    print("STAGE C DONE", flush=True)
# D: 128 pairs share the control drivers, 250 MHz
if stage in ("D", "all"):
    J = []
    for cl in (10, 30):
        J += [job("v1", 250e6, cl, 128), job("v3", 250e6, cl, 128), job("v4", 250e6, cl, 128, best_lfac(250e6, cl))]
    runall(J)
    print("STAGE D DONE", flush=True)
print("SWEEP DONE", flush=True)
