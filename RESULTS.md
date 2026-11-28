# Bard Guard — Test Results (updated Nov 28, 2026)

Plain-words summary of every test so far. All the raw data and code are in the folders listed at the bottom.

## Test 1 — Computer simulation (Nov 19, 2026)

A math model of the idea, run at 1,000 / 10,000 / 100,000 / 1,000,000 boxes, 10 repeats each, drift 0–0.5 rad per box.
Units are **simulation units, not real watts.**

| Mode | Heat per box (sim units) |
|---|---|
| Normal (baseline) | 1.959 |
| Checkerboard, no guard | 0.041 |
| Checkerboard + guard (guard powered from the wall) | 0.201 |
| Checkerboard + guard (guard powered by the harvest net) | 0.001 |

Same numbers at every size, from 1,000 up to 1 million boxes.
**What this means:** in the model, the two opposite switches cancel each other almost completely.
**Limit:** the model adds up the two switches' signals. It does not model how a real chip makes heat.

## Test 2 — Chip logic simulation (Nov 20, 2026)

The same idea written as real chip logic (Verilog) and simulated: 32 boxes × 200 cycles × 3 modes.
It matched the computer simulation to about 0.001 (normal 1.960, checkerboard 0.040, guard wall 0.201, guard net 0.001).
The guard corrected drift in 85% of box-cycles. All 6 edge checks passed.

## Test 3 — Real FPGA design on AWS F2, heat estimate (Nov 27–28, 2026)

1,024 boxes built for the real AWS F2 FPGA chip. Each mode was recorded switch by switch and fed into Vivado's heat estimator (67% of the chip's connections matched the recording).

| Mode | Whole chip | The 1,024 boxes alone |
|---|---|---|
| Normal | 5.169 W | 0.557 W |
| Checkerboard | 5.169 W | 0.557 W |
| Checkerboard + guard | 5.167 W | 0.555 W |

**What this means:** on this chip, all three modes made about the same heat. The guard's tiny drop came from about 1% fewer switch flips and is too small to count.
On an FPGA every switch flip makes its own heat, so pairs flipping in opposite directions don't cancel the chip's heat the way they cancel in the summed signal of Tests 1 and 2.

**Test conditions:** a light test, not a stress test — 100 microsecond recording (~97 on/off cycles per box), 250 MHz, 25°C room, medium heat sink, chip at about 27°C. The boxes made about 0.56 W of the chip's 5.17 W.
**Limit:** this is Vivado's estimate, not a meter reading.

## Test 4 — Big test on the real F2 card (Nov 28, 2026)

- **16,384 boxes** on the real AWS F2 FPGA card (the 32,768-box version didn't finish building in time, so the run used the 16,384 version as planned)
- Each main mode ran **10 real minutes**, read by the **card's own power meter** (a real meter reading, not an estimate — but it only shows **whole watts**)
- **Our own on-chip power surge readers**: 4 delay-line sensors spread across the chip, sampled every 4 ns. They count "big dips" — moments the chip's voltage sagged. Relative units, not volts.
- Every safety and counter check passed in every window.

### Heat (card power meter, whole watts)

| Mode | Average power |
|---|---|
| Boxes off | 8.0 W |
| Normal | 8.8 W |
| Checkerboard | 9.0 W |
| Checkerboard + guard | 9.0 W |

**What this means:** the 16,384 boxes add about 1 W, and all three modes come out the same. The meter can't see a difference smaller than 1 watt. All the extra settings (switch speed, drift, guard strength, how many boxes are on, near vs far) also read 8–9 W.

### Power surges (our on-chip readers, big dips over 10 minutes)

| Reader | Normal | Checkerboard | Checkerboard + guard |
|---|---|---|---|
| Sensor 2 | 1,160 million | 924 million | 614 million |
| Sensor 3 | 450 million | 289 million | 42 million |
| Sensor 0 | 3.1 million | 21 thousand | 102 thousand |
| Sensor 1 | 419 thousand | 1.53 million | 1.25 million |

With the boxes off, every reader counted zero big dips.

**What this means:** checkerboard, and even more checkerboard + guard, **cut the big voltage dips** on three of the four readers (about 10× fewer on sensor 3, about half on sensor 2). Sensor 1 went the other way, but its counts are small. So on this chip, pairing the switches didn't reduce heat, but it did **smooth out the power surges** — the same work gets done with fewer jolts.

**Limit:** one run; the readers give relative counts, not volts.

### One setting not to rely on

A heavier setting (the old Test 3 drift style) ran 1 minute per mode, back to back: normal 13 W, checkerboard 15.5 W, guard 17.5 W. The meter was already climbing during the normal minute (12 → 14 W), so this looks like the chip warming up, not the mode. Not counted as a result.

Raw data: `3-fpga-big/results/` (summary.txt, summary.json, windows.csv, calibration.json, run_info.json).

## Where the data is

| Folder | What's in it |
|---|---|
| `1-simulation/` | Test 1 code and full results (summary, every repeat, time series) |
| `2-fpga-small/` | Tests 2 and 3: chip logic, test benches, results, F2 build and heat scripts, design write-up |
| `3-fpga-big/` | Test 4: chip logic, surge readers, test program, scripts, local checks, and results |

AWS account details are replaced with placeholders like `YOUR-S3-BUCKET`.
