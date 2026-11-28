#!/usr/bin/env python3
"""Analyse the Bard Guard RTL sim: turn per-box phase errors into mean power
per mode with the sim's exact formulas, and compare with the 1M-box run.

Formulas (same as bard_guard_big_run.py, 2026-11-19):
  baseline:     2 * cos^2(d/2)
  checkerboard: 2 * sin^2(d/2)
  guard wall:   2 * sin^2(d_clamped/2) + 0.20   (10% overhead, sim assumption)
  guard net:    2 * sin^2(d_clamped/2)          (discharge net powers guard)
1 phase step = 2*pi/256 rad. Period 0 is dropped (drift was 0 from reset).
"""
import csv
import math
import os
import sys
from collections import defaultdict

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

HERE = os.path.dirname(os.path.abspath(__file__))
STEP = 2 * math.pi / 256.0
BIGRUN = {"baseline": 1.95885, "checkerboard": 0.04115,
          "guard_wall": 0.20117, "guard_net": 0.00117}

rows = []
with open(os.path.join(HERE, "results.csv")) as f:
    for r in csv.DictReader(f):
        if int(r["period"]) == 0:
            continue
        rows.append(r)

by_mode = defaultdict(list)
guard_rate = defaultdict(list)
for r in rows:
    m = int(r["mode"])
    by_mode[m].append(int(r["err_steps"]) * STEP)
    guard_rate[m].append(int(r["guard_active"]))

def mean(xs):
    return sum(xs) / len(xs)

power = {}
power["baseline"] = mean([2 * math.cos(d / 2) ** 2 for d in by_mode[0]])
power["checkerboard"] = mean([2 * math.sin(d / 2) ** 2 for d in by_mode[1]])
power["guard_wall"] = mean([2 * math.sin(d / 2) ** 2 for d in by_mode[2]]) + 0.20
power["guard_net"] = mean([2 * math.sin(d / 2) ** 2 for d in by_mode[2]])
grate = mean(guard_rate[2]) if guard_rate[2] else 0.0

print("=== BARD GUARD RTL SIM vs 1M-BOX SIM (mean power per box, sim units) ===")
print(f"boxes sampled: {len(set(r['box'] for r in rows))}  periods/mode: "
      f"{len(set(r['period'] for r in rows if r['mode'] == '0'))}  rows: {len(rows)}")
print(f"{'mode':<16}{'RTL sim':>10}{'1M-box sim':>12}{'diff':>10}")
for k in ["baseline", "checkerboard", "guard_wall", "guard_net"]:
    print(f"{k:<16}{power[k]:>10.5f}{BIGRUN[k]:>12.5f}{power[k] - BIGRUN[k]:>+10.5f}")
print(f"guard correction rate (mode 2): {grate:.1%} of box-periods "
      f"(guard had to clamp the drift)")
print(f"mean drift: baseline {mean(by_mode[0]) / STEP:.2f} steps, "
      f"checkerboard {mean(by_mode[1]) / STEP:.2f} steps, "
      f"guard (clamped) {mean(by_mode[2]) / STEP:.2f} steps")

# ---- edge proof: every switch edge in wave.csv vs the drift register ----
# For box 0, each B rising edge must land exactly drift steps after the
# A rising edge (baseline) or 128+drift steps after it (checkerboard).
# Drift comes from results.csv (box 0). The first B rise of each mode has
# no preceding A rise in the window (A was already high from reset) and
# is skipped. This is the deterministic replacement for the in-simulation
# self-check, which raced at the phase-wrap edge in Icarus.
drift0 = {}
with open(os.path.join(HERE, "results.csv")) as f:
    for r in csv.DictReader(f):
        if int(r["box"]) == 0:
            drift0[(int(r["mode"]), int(r["period"]))] = int(r["err_steps"])
waves = defaultdict(list)
with open(os.path.join(HERE, "wave.csv")) as f:
    for r in csv.DictReader(f):
        waves[int(r["mode"])].append(
            (int(r["clock"]), int(r["sw_a"]), int(r["sw_b"])))
edge_pass, edge_fail = 0, 0
edge_bad = []
for m in (0, 1, 2):
    wv = sorted(waves[m])
    base = wv[0][0]
    a_rises, b_rises = [], []
    prev_a, prev_b = wv[0][1], wv[0][2]
    for c, a, b in wv[1:]:
        if a and not prev_a:
            a_rises.append(c - base)
        if b and not prev_b:
            b_rises.append(c - base)
        prev_a, prev_b = a, b
    for br in b_rises:
        prior = [x for x in a_rises if x <= br]
        if not prior:
            continue
        ar = prior[-1]
        per = a_rises.index(ar) + 1
        d = drift0.get((m, per))
        if d is None:
            continue
        sep = br - ar
        exp = d if m == 0 else 128 + d
        if sep == exp:
            edge_pass += 1
        else:
            edge_fail += 1
            edge_bad.append((m, per, sep, exp))
print(f"EDGE CHECK (box 0 waveforms vs drift register): "
      f"pass={edge_pass} fail={edge_fail}")
if edge_fail == 0:
    print("EDGE CHECK PASSED: every switch edge landed exactly where the "
          "drift said it should.")
else:
    print(f"EDGE CHECK FAILED: {edge_bad[:10]}")

# ---- plot 1: power comparison ----
labels = ["Baseline", "Checkerboard\n(no guard)", "Guard\n(wall-powered)", "Guard\n(net-powered)"]
rtl = [power["baseline"], power["checkerboard"], power["guard_wall"], power["guard_net"]]
big = [BIGRUN["baseline"], BIGRUN["checkerboard"], BIGRUN["guard_wall"], BIGRUN["guard_net"]]
x = range(len(labels))
fig, ax = plt.subplots(figsize=(8, 4.5))
w = 0.36
ax.bar([i - w / 2 for i in x], rtl, w, label="RTL sim (32 boxes x 199 periods)")
ax.bar([i + w / 2 for i in x], big, w, label="1M-box Python sim")
ax.set_xticks(list(x))
ax.set_xticklabels(labels)
ax.set_ylabel("Mean power per box (normalized sim units)")
ax.set_title("Bard Guard: RTL simulation vs 1M-box simulation")
ax.legend()
ax.grid(axis="y", alpha=0.3)
for i, v in enumerate(rtl):
    ax.text(i - w / 2, v + 0.05, f"{v:.3f}", ha="center", fontsize=9)
for i, v in enumerate(big):
    ax.text(i + w / 2, v + 0.05, f"{v:.3f}", ha="center", fontsize=9)
fig.tight_layout()
fig.savefig(os.path.join(HERE, "power_compare.png"), dpi=150)
print("wrote power_compare.png")

# ---- plot 2: timing diagram, box 0, first 2 periods of each mode ----
waves = defaultdict(list)
with open(os.path.join(HERE, "wave.csv")) as f:
    for r in csv.DictReader(f):
        waves[int(r["mode"])].append(
            (int(r["clock"]), int(r["sw_a"]), int(r["sw_b"]), int(r["guard"])))
fig, axes = plt.subplots(3, 1, figsize=(9, 6), sharex=True)
names = ["Baseline (in phase)", "Checkerboard (180 deg, no guard)",
         "Checkerboard + guard"]
for m, ax in enumerate(axes):
    wv = sorted(waves[m])
    base = wv[0][0]
    clk = [c - base for c, _, _, _ in wv[:512]]
    a = [s for _, s, _, _ in wv[:512]]
    b = [s for _, _, s, _ in wv[:512]]
    ax.step(clk, a, where="post", label="Switch A (Black)", linewidth=1.2)
    ax.step(clk, b, where="post", label="Switch B (White)", linewidth=1.2)
    ax.set_ylim(-0.2, 1.4)
    ax.set_yticks([0, 1])
    ax.set_title(names[m])
    ax.grid(alpha=0.3)
axes[0].legend(loc="upper right", fontsize=9)
axes[2].set_xlabel("Clocks (1 period = 256 clocks)")
fig.suptitle("Bard Guard box 0: switch waveforms (RTL simulation)")
fig.tight_layout()
fig.savefig(os.path.join(HERE, "timing.png"), dpi=150)
print("wrote timing.png")
