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

## Test 5 — The chain idea (circuit simulation, Nov 28, 2026)

Kevin's idea: instead of every switch dumping its charge away, pass it down
the line into the next switch, so the same bit of power keeps getting reused.
His harvest net would scoop up the splash lost in the handoff — in the test
the net is a small coil between the switches.

This ran in a circuit simulator (ngspice, free) on a model of real transistors,
not on a real chip. The AWS card can't test this: its switches are built in
and can't be rewired to pass charge along. 8 Black/White pairs, 250 MHz
(same speed as the F2 card), plus 100 MHz and 50 MHz checks.

### Big load (each switch driving a long wire, 100 fF)

| Version | Heat vs normal |
|---|---|
| Normal | — |
| Checkerboard | same as normal |
| Chain (pour straight into the next switch) | **26% less heat** |
| Chain + coil net | **46% less heat** |

At 100 MHz the coil version cut heat 49%; at 200 fF load and 100 MHz, 61%.

### Small load (each switch driving a tiny local switch, 10 fF)

| Version | Heat vs normal |
|---|---|
| Chain | **about twice the heat (+104%)** |
| Chain + coil net | **+81%** |

The extra little gates that do the pouring have to flip too. On a big switch
that cost is small next to what it saves. On a tiny switch it costs more
than it saves.

### How big a switch has to be before the chain starts winning

Load per switch swept from 5 to 300 fF:

| Version | Break-even load (250 MHz) | Break-even load (100 MHz) |
|---|---|---|
| Chain (direct pour) | ~45 fF | ~49 fF |
| Chain + coil net | **~26 fF** | ~28 fF |

26 fF is about a wire 130 µm long crossing the chip. An ordinary logic gate
drives about 1–5 fF, far below break-even, so the chain makes ordinary
logic hotter. The chain pays off on big lines: long wires and buses, clock
lines, memory lines, and pins to the outside world. Sharing one helper
across more boxes barely moved the number (32 pairs: ~25 fF) — the cost is
the pouring gate at every single switch, and sharing can't remove that.

A coil for every box would be too big to fit on a chip. One shared coil for
a whole bank of boxes does fit, and real processors already use that trick
(resonant clocking).

**What this means:** use normal switches for the thinking parts, and the
chain plus the coil net on the big power-hungry lines. Those lines are a big
share of a chip's heat.

**Limits:** this is a computer model of one transistor type at room
temperature, not a real chip. It needs a custom chip to build for real —
an FPGA can't do it.

Raw data and code: `4-chain-sim/` (README.md with every table, chain_sim.py,
sweep_breakeven.py, results.json, results_breakeven.json, netlists/).
Transistor model: PTM 45 nm High-Performance (Arizona State University Predictive Technology Model).

## Where the data is

| Folder | What's in it |
|---|---|
| `1-simulation/` | Test 1 code and full results (summary, every repeat, time series) |
| `2-fpga-small/` | Tests 2 and 3: chip logic, test benches, results, F2 build and heat scripts, design write-up |
| `3-fpga-big/` | Test 4: chip logic, surge readers, test program, scripts, local checks, and results |
| `4-chain-sim/` | Test 5: chain circuit simulation (ngspice netlists, scripts, results) |

AWS account details are replaced with placeholders like `YOUR-S3-BUCKET`.
