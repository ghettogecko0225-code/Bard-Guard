#!/usr/bin/env python3
"""
Bard Guard — Big Run, fresh from Step 1
Hive Pulse Interactive, Kevin Neely, Nov 2026

MODEL — written down so the numbers are honest, not a stub:
- Each box = [Black switch A + White switch B + (Step 2 only) tiny guard]
- Base power: 1.0 unit per switch per cycle, so 2.0 units per box if
  nothing cancels. Units are NORMALIZED sim units, not real watts.
  Real watts only come later on F1 FPGA (Test Plan Step 3).
- Drift: per box per cycle, phase error delta ~ Uniform(0, 0.5) rad,
  exactly as the Addendum says: "Add random thermal drift per box
  (0 to 0.5 rad)".
- Step 1 Baseline — 2 switches normal, in phase:
    power_per_box = 2 * cos^2(delta/2)
    (phasor sum of two in-phase switches, slightly drifted apart)
- Step 2 Checkerboard, NO guard (control):
    ideal phase difference = pi (180 deg), error = delta
    power_per_box = 2 * sin^2(delta/2)
    (phasor sum of two opposite switches: 1 + cos(pi+delta) magnitude)
- Step 2 Checkerboard + Guard (the real test):
    guard holds 180 deg to within 0.05 rad (~2.9 deg):
    delta_guard = min(delta, 0.05)
    power_per_box = 2 * sin^2(delta_guard/2) + guard_overhead
    guard_overhead = 0.20 units per box = 10% of baseline 2.0,
    per Addendum: dumb guard ~2 transistors, ~10% overhead if simple.
    Also reported: guard powered by discharge net (overhead 0 from
    wall), as a separate variant — the net is untested, so the
    wall-powered number is the conservative primary result.
- Heat in this sim = uncancelled power above, same normalized units.
- Ladder: N = 1,000 / 10,000 / 100,000 / 1,000,000 boxes
  Cycles: 200 clock cycles per repeat
  Repeats: 10 independent repeats per N, fixed seeds for reproducibility
  Seed base: 20261119

Outputs (all in --out-dir):
  bard_guard_big_run_summary.json  — aggregated mean/std/CI per N/condition
  bard_guard_big_run_repeats.csv   — one row per repeat
  bard_guard_big_run_timeseries.csv — mean power per box per cycle,
    averaged across repeats, per N/condition
  bard_guard_big_run_model.txt     — this model, in plain language
"""
import argparse
import csv
import json
import math
import os
import time

import numpy as np

BASE_SEED = 20261119
GUARD_CLAMP_RAD = 0.05
GUARD_OVERHEAD = 0.20  # 10% of 2.0 baseline units per box


def run_condition(n_boxes, cycles, rng):
    """Run one repeat for all three conditions, sharing the same drift
    draws so Step 1 vs Step 2 compare on identical noise.
    Returns dict of mean power per box per condition, and per-cycle
    means (arrays length cycles)."""
    # drift delta per box per cycle, shape (cycles, n_boxes)
    # For n=1M and cycles=200 this is 200M floats if done at once,
    # so stream cycle by cycle.
    base_cycle = np.empty(cycles, dtype=np.float64)
    cb_cycle = np.empty(cycles, dtype=np.float64)
    guard_cycle = np.empty(cycles, dtype=np.float64)
    guard_net_cycle = np.empty(cycles, dtype=np.float64)

    for t in range(cycles):
        delta = rng.uniform(0.0, 0.5, size=n_boxes)
        # Step 1 baseline
        base_cycle[t] = float(np.mean(2.0 * np.cos(delta / 2.0) ** 2))
        # Step 2 checkerboard, no guard
        cb_cycle[t] = float(np.mean(2.0 * np.sin(delta / 2.0) ** 2))
        # Step 2 with guard, wall-powered
        d_guard = np.minimum(delta, GUARD_CLAMP_RAD)
        guard_cycle[t] = float(
            np.mean(2.0 * np.sin(d_guard / 2.0) ** 2) + GUARD_OVERHEAD
        )
        # Step 2 with guard, net-powered (guard overhead 0)
        guard_net_cycle[t] = float(np.mean(2.0 * np.sin(d_guard / 2.0) ** 2))

    return {
        "baseline": float(np.mean(base_cycle)),
        "checkerboard_no_guard": float(np.mean(cb_cycle)),
        "checkerboard_guard_wall": float(np.mean(guard_cycle)),
        "checkerboard_guard_net": float(np.mean(guard_net_cycle)),
        "per_cycle": {
            "baseline": base_cycle,
            "checkerboard_no_guard": cb_cycle,
            "checkerboard_guard_wall": guard_cycle,
            "checkerboard_guard_net": guard_net_cycle,
        },
    }


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out-dir", default=".")
    ap.add_argument("--cycles", type=int, default=200)
    ap.add_argument("--repeats", type=int, default=10)
    ap.add_argument(
        "--n-list", default="1000,10000,100000,1000000",
        help="comma-separated box counts",
    )
    ap.add_argument("--quick", action="store_true",
                    help="small test: N=1000 only, 20 cycles, 2 repeats")
    args = ap.parse_args()

    if args.quick:
        n_list = [1000]
        cycles = 20
        repeats = 2
    else:
        n_list = [int(x) for x in args.n_list.split(",") if x.strip()]
        cycles = args.cycles
        repeats = args.repeats

    os.makedirs(args.out_dir, exist_ok=True)
    started = time.time()
    conditions = [
        "baseline",
        "checkerboard_no_guard",
        "checkerboard_guard_wall",
        "checkerboard_guard_net",
    ]

    summary = {
        "project": "Bard Guard — Big Run, fresh from Step 1",
        "creator": "Kevin Neely, Hive Pulse Interactive, Caldwell, ID",
        "date": "2026-11-19",
        "model": {
            "base_power_per_box_units": 2.0,
            "drift_rad": "Uniform(0, 0.5) per box per cycle",
            "guard_clamp_rad": GUARD_CLAMP_RAD,
            "guard_overhead_units_per_box_wall": GUARD_OVERHEAD,
            "guard_overhead_note": "10% of baseline, dumb guard ~2 transistors, per Addendum",
            "units": "normalized sim units, NOT real watts. Real watts only on F1 FPGA Step 3.",
            "cycles_per_repeat": cycles,
            "repeats_per_n": repeats,
            "seed_base": BASE_SEED,
        },
        "results": {},
    }

    repeat_rows = []
    ts_rows = []

    for n in n_list:
        print(f"N={n}: running {repeats} repeats x {cycles} cycles...", flush=True)
        per_repeat = {c: [] for c in conditions}
        per_cycle_sum = {c: np.zeros(cycles, dtype=np.float64) for c in conditions}

        for r in range(repeats):
            seed = BASE_SEED + n + r * 1000
            rng = np.random.default_rng(seed)
            out = run_condition(n, cycles, rng)
            row = {"n_boxes": n, "repeat": r, "seed": seed, "cycles": cycles}
            for c in conditions:
                per_repeat[c].append(out[c])
                per_cycle_sum[c] += out["per_cycle"][c]
                row[c] = out[c]
            # improvements vs baseline for this repeat
            row["improvement_guard_wall_pct"] = (
                (out["baseline"] - out["checkerboard_guard_wall"])
                / out["baseline"] * 100.0
            )
            row["improvement_guard_net_pct"] = (
                (out["baseline"] - out["checkerboard_guard_net"])
                / out["baseline"] * 100.0
            )
            row["improvement_no_guard_pct"] = (
                (out["baseline"] - out["checkerboard_no_guard"])
                / out["baseline"] * 100.0
            )
            repeat_rows.append(row)
            print(f"  repeat {r}: baseline={out['baseline']:.6f} "
                  f"guard_wall={out['checkerboard_guard_wall']:.6f} "
                  f"guard_net={out['checkerboard_guard_net']:.6f}", flush=True)

        n_res = {}
        for c in conditions:
            vals = np.array(per_repeat[c], dtype=np.float64)
            mean = float(np.mean(vals))
            std = float(np.std(vals, ddof=1)) if len(vals) > 1 else 0.0
            ci95 = 1.96 * std / math.sqrt(len(vals)) if len(vals) > 1 else 0.0
            n_res[c] = {
                "mean_power_per_box": mean,
                "std_across_repeats": std,
                "min_repeat": float(np.min(vals)),
                "max_repeat": float(np.max(vals)),
                "ci95_half_width": float(ci95),
                "total_power_all_boxes_mean": mean * n,
            }
        base_mean = n_res["baseline"]["mean_power_per_box"]
        for key, cond in [
            ("improvement_guard_wall_pct", "checkerboard_guard_wall"),
            ("improvement_guard_net_pct", "checkerboard_guard_net"),
            ("improvement_no_guard_pct", "checkerboard_no_guard"),
        ]:
            n_res[key] = float(
                (base_mean - n_res[cond]["mean_power_per_box"]) / base_mean * 100.0
            )
        summary["results"][str(n)] = n_res

        # timeseries: mean across repeats per cycle
        for t in range(cycles):
            ts = {"n_boxes": n, "cycle": t}
            for c in conditions:
                ts[c] = float(per_cycle_sum[c][t] / repeats)
            ts_rows.append(ts)

    summary["elapsed_seconds"] = float(time.time() - started)
    summary["status"] = "complete"

    with open(os.path.join(args.out_dir, "bard_guard_big_run_summary.json"), "w") as f:
        json.dump(summary, f, indent=2)

    with open(os.path.join(args.out_dir, "bard_guard_big_run_repeats.csv"), "w", newline="") as f:
        fields = ["n_boxes", "repeat", "seed", "cycles"] + conditions + [
            "improvement_guard_wall_pct",
            "improvement_guard_net_pct",
            "improvement_no_guard_pct",
        ]
        w = csv.DictWriter(f, fieldnames=fields)
        w.writeheader()
        for r in repeat_rows:
            w.writerow({k: r[k] for k in fields})

    with open(os.path.join(args.out_dir, "bard_guard_big_run_timeseries.csv"), "w", newline="") as f:
        fields = ["n_boxes", "cycle"] + conditions
        w = csv.DictWriter(f, fieldnames=fields)
        w.writeheader()
        for r in ts_rows:
            w.writerow({k: r[k] for k in fields})

    with open(os.path.join(args.out_dir, "bard_guard_big_run_model.txt"), "w") as f:
        f.write(__doc__)

    print(json.dumps(summary, indent=2))
    print(f"Done in {time.time() - started:.1f}s. Files in {args.out_dir}")


if __name__ == "__main__":
    main()
