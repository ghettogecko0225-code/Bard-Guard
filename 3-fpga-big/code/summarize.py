#!/usr/bin/env python3
"""Bard Guard step 4 -- turn readings.jsonl into JSON + CSV results.

Usage: summarize.py <results dir>
Reads  readings.jsonl (one line per 30 s reading, written by bg_tool),
       calibration.json, info.json
Writes summary.json   per-window results + calibration + run facts
       windows.csv    one row per window
       readings.csv   one row per reading (heat over time)
       summary.txt    plain-words table

Units: power = the F2 card's own Vccint meter, whole watts (a METER reading,
not an estimate). "Average" is the meter's own average over that 30 s slot
(meter cleared each reading). Surge readers = RELATIVE units (delay-line
taps, higher = faster logic, a dip = lower number), not volts. Rising-edge
samples are the calibrated ones; falling-edge samples are kept too.
"""
import csv
import json
import os
import re
import sys

RE = {
    "last": re.compile(r"Last measured:\s*(\d+)\s*watts"),
    "avg": re.compile(r"Average:\s*(\d+)\s*watts"),
    "max": re.compile(r"Max measured:\s*(\d+)\s*watts"),
}


def meter(raw):
    out = {}
    for k, r in RE.items():
        m = r.search(raw or "")
        out[k] = int(m.group(1)) if m else None
    return out


def mean(xs):
    xs = [x for x in xs if x is not None]
    return sum(xs) / len(xs) if xs else None


def main():
    d = sys.argv[1]
    rows = []
    with open(os.path.join(d, "readings.jsonl")) as f:
        for ln, line in enumerate(f, 1):
            line = line.strip()
            if not line:
                continue
            try:
                rows.append(json.loads(line))
            except json.JSONDecodeError as e:
                print(f"WARNING: readings.jsonl line {ln} unreadable: {e}")
    if not rows:
        print("FATAL: no readings")
        sys.exit(2)
    cal = None
    p = os.path.join(d, "calibration.json")
    if os.path.exists(p):
        cal = json.load(open(p))
    info = None
    p = os.path.join(d, "info.json")
    if os.path.exists(p):
        info = json.load(open(p))

    order, wins = [], {}
    for r in rows:
        r["meter"] = meter(r.get("meter_raw"))
        if r["label"] not in wins:
            wins[r["label"]] = []
            order.append(r["label"])
        wins[r["label"]].append(r)

    # readings.csv (heat over time)
    with open(os.path.join(d, "readings.csv"), "w", newline="") as f:
        w = csv.writer(f)
        hdr = ["window", "reading", "t_rel_s", "unix_time", "mode", "run", "divider", "drift", "guard",
               "groups", "legacy", "boxes_on", "meter_last_W", "meter_avg_W", "meter_max_W", "pwr_state",
               "d_a_edges", "d_b_edges", "d_guard", "d_periods", "counter_check"]
        for s in range(4):
            hdr += [f"s{s}_rise_mean", f"s{s}_rise_min", f"s{s}_rise_max", f"s{s}_rise_below_thr",
                    f"s{s}_fall_mean", f"s{s}_fall_min"]
        w.writerow(hdr)
        for r in rows:
            row = [r["label"], r["reading"], r["t_rel_s"], r["unix_time"], r["mode"], r["run"], r["divider"],
                   r["drift"], r["guard"], r["groups"], r["legacy"], r["boxes_on"], r["meter"]["last"],
                   r["meter"]["avg"], r["meter"]["max"], r["pwr_state"], r["d_a_edges"], r["d_b_edges"],
                   r["d_guard"], r["d_periods"], r["counter_check"]]
            for s in r["sensors"]:
                row += [round(s["rising"]["mean"], 4), s["rising"]["min"], s["rising"]["max"],
                        s["rising"]["below_thr"], round(s["falling"]["mean"], 4), s["falling"]["min"]]
            w.writerow(row)

    # per window
    out_w = []
    for lab in order:
        rs = wins[lab]
        last = rs[-1]
        secs = last["t_rel_s"]
        sens = []
        for s in range(4):
            ri = [r["sensors"][s]["rising"] for r in rs]
            fa = [r["sensors"][s]["falling"] for r in rs]
            cnt = sum(x["count"] for x in ri)
            sens.append({
                "sensor": s,
                "rising_mean": (sum(x["sum"] for x in ri) / cnt) if cnt else None,
                "rising_deepest_dip_min": min(x["min"] for x in ri),
                "rising_max": max(x["max"] for x in ri),
                "rising_big_dips_below_thr": sum(x["below_thr"] for x in ri),
                "rising_samples": cnt,
                "falling_mean": (sum(x["sum"] for x in fa) / max(1, sum(x["count"] for x in fa))),
                "falling_min": min(x["min"] for x in fa),
                "rising_hist": [sum(x["hist"][b] for x in ri) for b in range(16)],
            })
        fails = [r["counter_check"] for r in rs if str(r["counter_check"]).startswith("FAIL")]
        rate = (last["a_edges"] / secs) if secs else None
        out_w.append({
            "window": lab, "mode": last["mode"], "run": last["run"], "divider": last["divider"],
            "drift": last["drift"], "guard": last["guard"], "groups": last["groups"], "legacy": last["legacy"],
            "boxes_on": last["boxes_on"], "seconds": round(secs, 3), "readings": len(rs),
            "meter_avg_of_slot_averages_W": mean([r["meter"]["avg"] for r in rs]),
            "meter_max_W": max([r["meter"]["max"] for r in rs if r["meter"]["max"] is not None], default=None),
            "meter_last_values_W": [r["meter"]["last"] for r in rs],
            "a_edges": last["a_edges"], "b_edges": last["b_edges"], "guard_corrections": last["guard_corrections"],
            "periods": last["periods"], "run_cycles": last["run_cycles"],
            "a_edges_per_s": rate,
            "counter_check": "ok" if not fails else fails,
            "sensors": sens,
        })

    summary = {
        "what": "Bard Guard step 4 big test on AWS F2 (one card, slot 0)",
        "units": {"power": "F2 card Vccint meter, whole watts (meter reading, not an estimate)",
                  "sensors": "relative delay-line taps (not volts); lower = slower logic = voltage dip"},
        "info": info, "calibration": cal, "windows": out_w,
        "counter_check_failures": sum(1 for x in out_w if x["counter_check"] != "ok"),
    }
    json.dump(summary, open(os.path.join(d, "summary.json"), "w"), indent=1)

    with open(os.path.join(d, "windows.csv"), "w", newline="") as f:
        w = csv.writer(f)
        hdr = ["window", "mode", "run", "divider", "drift", "guard", "groups", "legacy", "boxes_on", "seconds",
               "readings", "meter_avg_W", "meter_max_W", "a_edges", "b_edges", "guard_corrections", "periods",
               "counter_check"]
        for s in range(4):
            hdr += [f"s{s}_rise_mean", f"s{s}_deepest_dip", f"s{s}_big_dips"]
        w.writerow(hdr)
        for x in out_w:
            row = [x["window"], x["mode"], x["run"], x["divider"], x["drift"], x["guard"], x["groups"],
                   x["legacy"], x["boxes_on"], x["seconds"], x["readings"], x["meter_avg_of_slot_averages_W"],
                   x["meter_max_W"], x["a_edges"], x["b_edges"], x["guard_corrections"], x["periods"],
                   "ok" if x["counter_check"] == "ok" else "FAIL"]
            for s in x["sensors"]:
                row += [None if s["rising_mean"] is None else round(s["rising_mean"], 3),
                        s["rising_deepest_dip_min"], s["rising_big_dips_below_thr"]]
            w.writerow(row)

    with open(os.path.join(d, "summary.txt"), "w") as f:
        f.write("Bard Guard step 4 -- card meter (whole watts) and surge readers (relative units)\n")
        f.write(f"{'window':38s} {'avg W':>6s} {'max W':>6s} {'s0 mean':>8s} {'s0 dip':>6s} "
                f"{'s2 mean':>8s} {'s2 dip':>6s} check\n")
        for x in out_w:
            s0, s2 = x["sensors"][0], x["sensors"][2]
            av = x["meter_avg_of_slot_averages_W"]
            f.write(f"{x['window']:38s} {('%.2f' % av) if av is not None else '-':>6s} "
                    f"{str(x['meter_max_W']):>6s} "
                    f"{('%.2f' % s0['rising_mean']) if s0['rising_mean'] is not None else '-':>8s} "
                    f"{s0['rising_deepest_dip_min']:>6d} "
                    f"{('%.2f' % s2['rising_mean']) if s2['rising_mean'] is not None else '-':>8s} "
                    f"{s2['rising_deepest_dip_min']:>6d} "
                    f"{'ok' if x['counter_check'] == 'ok' else 'FAIL'}\n")
    print(open(os.path.join(d, "summary.txt")).read())


if __name__ == "__main__":
    main()
