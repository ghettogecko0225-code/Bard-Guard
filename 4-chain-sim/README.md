# Bard Guard step 5: "chain" circuit simulation (Nov 28, 2026)

This ran on Muse's own computer with ngspice 42 (free and open source). There was no AWS and no cost.
Transistors: **PTM 45 nm High-Performance BSIM4** (the Arizona State University Predictive Technology Model, 1.0 V). The model card is in `models/PTM45nm_HP.sp`, copied from a UC Davis course page.
I didn't use SkyWater sky130 because the full kit is a multi-GB download, and PTM is a standard published model.

## What was simulated
- A chain of **8 Black/White pairs (16 switches)**. Each switch drives a load: **10 fF** (a small local load) or **100 fF** (a long wire or big fan-out).
- Every switch goes 0 → 1 V → 0 once per clock in every version, so the switching work is the same.
- Heat = all energy drawn from the supply per clock, in steady state. That covers the drivers plus every control buffer that drives the extra switches. Shown **per pair per clock**, in femtojoules (fJ).
- Clock: 250 MHz (same as F2), 100 MHz, 50 MHz.

| Version | What it is | Parts per pair |
|---|---|---|
| v1 Normal | All switches flip together, plain CMOS | 4 transistors |
| v2 Checkerboard | Black and White flip opposite, plain CMOS | 4 transistors |
| v3 Chain | At each flip, the drivers go off and the falling switch pours its charge straight into its rising partner through a pass switch. Then the drivers finish. | 12 transistors + shared control lines |
| v4 Chain + coil | Same as v3, but the pour goes through a coil (inductor, Q=10), timed to half a swing | 12 transistors + a share of one coil |
| v5 Adiabatic | Each switch charges slowly from a ramping "power clock" | 4 transistors + shared resonant power clock (coil) |

## Sanity check
v1 at 100 fF: 203.65 fJ from the drivers per pair per clock. The textbook value is C·V² × 2 switches = 200 fJ. ✔ (The extra 2% is the drivers' own capacitance and short-circuit current.)
v1 and v2 match to 0.01 fJ in every run, the same thing the F2 card showed.

## Results: heat per pair per clock (fJ), and % vs normal

### Small load, 10 fF per switch
| Clock | Normal | Checkerboard | Chain (direct pour) | Chain + coil | Adiabatic (ideal clock) | Adiabatic (with a Q=10 clock generator, est.) |
|---|---|---|---|---|---|---|
| 250 MHz | 32.97 | 32.97 (0%) | 67.34 (**+104%**) | 59.76 (**+81%**) | 0.25 | ~6.5 (−80%) |
| 100 MHz | 36.79 | 36.79 (0%) | 75.34 (+105%) | 67.69 (+84%) | 0.13 | ~6.4 (−83%) |
| 50 MHz | 39.31 | 39.30 (0%) | 81.11 (+106%) | 73.93 (+88%) | 0.11 | ~6.4 (−84%) |

### Big load, 100 fF per switch
| Clock | Normal | Checkerboard | Chain (direct pour) | Chain + coil | Adiabatic (ideal clock) | Adiabatic (with a Q=10 clock generator, est.) |
|---|---|---|---|---|---|---|
| 250 MHz | 213.07 | 213.07 (0%) | 158.09 (**−26%**) | 121.66 (−43%); retuned coil 114.49 (**−46%**) | 14.09 | ~77 (−64%) |
| 100 MHz | 216.83 | 216.83 (0%) | 165.72 (−24%) | 110.59 (−49%) | 5.76 | ~69 (−68%) |
| 50 MHz | 219.19 | 219.19 (0%) | 171.97 (−22%) | 116.87 (−47%) | 2.94 | ~66 (−70%) |

Coil quality at 250 MHz / 10 fF: Q=5 → 61.06, Q=10 → 59.76, Q=30 → 58.89 fJ.

## The splash, measured
- **Direct pour (v3):** the two switches meet at **0.50–0.53 V**, half each. Half of the energy that moved splashes out as heat in the pass switch. The drivers then only top up the second half, so driver energy falls by about 45% (203.65 → 112.66 fJ at 100 fF).
- **Through the coil (v4):** the rising switch gets **0.82–0.86 of the way** (10 fF) or ~0.71 (100 fF) before the drivers take over. The coil's swing carries the charge across instead of splashing it. The rest is lost in the coil's and pass switches' resistance.

## Plain-words meaning
1. **The chain idea works on the load:** pouring into the next switch cuts the energy the drivers pull, by about half with a direct pour and more with a coil.
2. **But the extra switches cost energy too.** Their gates have to be flipped twice every clock. With a small load (10 fF), that cost is bigger than the saving, so the chain makes **about twice the heat**. With a big load (100 fF), the chain wins: **−22 to −26%** direct, **−43 to −49%** with the coil.
3. **The coil (harvest net as a coil) beats the direct pour every time.** That's Kevin's "scoop up the splash" idea, and the simulation backs it.
4. **Adiabatic slow charging** gave the biggest cut (−64 to −84% even after a rough generator-loss estimate). It's a best case, though. Its switches are always on, it does no real logic, and the generator loss is an estimate, not simulated.
5. Slower clocks help the coil and adiabatic versions only a little. The transistors leak (this is a "high-performance", leaky model), so slower clocks give leakage more time per clock in every version.

## Coil size: is it realistic on a chip?
Coil needed (tuned) for this 8-pair chain:
- 10 fF loads: **412 nH at 250 MHz**, 2.6 µH at 100 MHz, 10 µH at 50 MHz
- 100 fF loads: **~41–63 nH at 250 MHz**

Coils you can build on a chip are about **1–10 nH** (a spiral roughly 100–300 µm across). So **one coil per box is not realistic.**
**One shared coil per big bank is realistic.** The coil needed shrinks as more boxes share it. For 16,384 boxes at 10 fF, it's about **0.2 nH at 250 MHz**, which is easy (even package wiring has that much). This is how "resonant clocking" works on real commercial processors.
A faster pour window also means a smaller coil.

## Main limits (honest)
- This is a simulation with a *predictive* transistor model, not a real chip. Only one model was used (45 nm), with one corner, at room temperature.
- The control buffers here are shared by only 8 pairs. In a big array the control cost per pair would be smaller, so the 10 fF chain result is a worst case. That wasn't simulated.
- The coil is an ideal inductor with a series resistance set by Q. Real on-chip coils also have stray capacitance, and they couple to neighbours.
- Adiabatic generator loss is a formula estimate (2π/Q × C·V² per pair per clock), not simulated.
- Timing is ideal: the coil switch opens exactly at the right moment. A real chip needs a timing circuit, which adds parts.
- An FPGA (like the F2 card) can't do any of this, because its switches are fixed. This needs a custom chip (ASIC).

## Files
- `chain_sim.py`: builds and runs one netlist (all 5 versions)
- `sweep.py`: runs the full matrix → `results.json`
- `results_v4_retune_100fF.json`: coil retune at 100 fF / 250 MHz
- `netlists/*.cir`, `netlists/*.log`: every netlist and ngspice output
- `models/PTM45nm_HP.sp`: transistor model card
- Re-run: `apt-get install ngspice` (the system install doesn't survive a VM restart), then `python3 sweep.py`

---

# Step 5b: break-even load (Nov 28, 2026)

Kevin asked how big a switch's load has to be before the chain starts saving heat. Same setup as above (ngspice 42, PTM 45 nm HP, 1.0 V, same transistor sizes). Load per switch swept 5 → 300 fF. The coil was retuned at every load (4 coil sizes tried, best kept). Scripts: `sweep_breakeven.py` → `results_breakeven_raw.json` (every sim) and `results_breakeven.json` (summary).

**Sanity check:** normal heat rises by exactly 2.00 fJ per pair for every extra 1 fF of load (textbook C·V² × 2 switches = 2.0). Checkerboard = normal at every load tested (5, 50, 300 fF).

## Heat per pair per clock, 250 MHz, 8 pairs (fJ, and % vs normal)
| Load per switch | Normal | Chain (direct pour) | Chain + coil |
|---|---|---|---|
| 5 fF | 22.89 | 62.13 (+171%) | 58.31 (+155%) |
| 10 fF | 32.97 | 67.34 (+104%) | 58.92 (+79%) |
| 20 fF | 53.04 | 77.53 (+46%) | 61.98 (+17%) |
| 30 fF | 73.06 | 87.61 (+20%) | 66.44 (**−9%**) |
| 50 fF | 113.08 | 107.68 (**−5%**) | 76.41 (−32%) |
| 75 fF | 163.08 | 132.77 (−19%) | 94.50 (−42%) |
| 100 fF | 213.07 | 158.09 (−26%) | 114.49 (−46%) |
| 150 fF | 313.05 | 210.45 (−33%) | 161.63 (**−48%**) |
| 200 fF | 413.03 | 266.18 (−36%) | 218.12 (−47%) |
| 300 fF | 612.96 | 388.44 (−37%) | 347.84 (−43%) |

## Break-even loads (where the chain first makes less heat than normal)
| Setting | Chain (direct pour) | Chain + coil |
|---|---|---|
| 250 MHz, 8 pairs share controls | **~45 fF** | **~26 fF** |
| 100 MHz, 8 pairs | ~49 fF | ~28 fF |
| 250 MHz, 32 pairs share controls | ~43 fF | ~25 fF |
| 250 MHz, 128 pairs share controls | not reached by 30 fF (worse) | not reached by 30 fF (worse) |

100 MHz, coil: −33% at 50 fF, −53% at 100 fF, −61% at 200 fF (slower clock gives the coil more time, so it wins more at big loads).

## What wider sharing did
- 32 pairs: only ~1 fF of break-even improvement. The extra cost is **not** the shared drivers; it's the gates of the pass switches and the stacked drivers that sit at every single switch and have to flip twice per clock. Sharing can't remove that.
- 128 pairs: got **worse** for both normal and chain (e.g. 10 fF chain 88.4 vs 67.3 fJ). The shared control lines get long and slow with this driver sizing, and slow edges waste energy. A better driver chain would fix that, but it still can't beat the 32-pair number much, for the reason above.

## What loads that big are, in the real world
- Wire on a 45 nm chip: about **0.2 fF per µm** (Intel 45 nm metal 1–3; Duke CompSci 220 lecture slides, from Krste Asanović, MIT).
- Transistor gate: about **1 fF per µm of width** (standard VLSI course figure; ~2 fF/µm worst case).
- An ordinary logic gate at 45 nm drives roughly **1–5 fF** (a few small gate inputs + a short local wire). That is **far below** break-even, so the chain makes ordinary logic hotter.
- **~26 fF (coil break-even) ≈ 130 µm of wire; ~45 fF (direct pour) ≈ 225 µm; 100 fF ≈ 0.5 mm.**
- Switches with loads that big: long wires and buses across a block, big fan-out control/enable lines, clock lines (whole clock nets are hundreds of pF), memory bit/word lines, and I/O pins (off-chip ~pF per pin, e.g. ~3 pF per bus bit). These are exactly where resonant/charge-recycling tricks are used in industry today.

## Limits
- Same predictive model, one corner, room temperature, ideal timing (see main limits above).
- Pass switches and drivers were kept the same size at every load. At 300 fF the pour doesn't finish in time and savings fall back (−48% → −43%); bigger pass switches would help big loads. Smaller pass switches could lower break-even a bit for small loads; not simulated.
- 128-pair runs used only 10 and 30 fF (each sim is slow on this computer).
