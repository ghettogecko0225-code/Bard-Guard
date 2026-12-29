# Bard Guard is evolving: Hive Spark Evolution → Storm Bard

*December 28, 2026 — Hive Pulse Interactive*

## The rule: Hive Spark Evolution

When more than about 75–80% of an idea fails, the idea must **evolve** — keep the spark, change the form. It does not get hit with the same hammer again.

Bard Guard just crossed that line, so Bard Guard is evolving. This file is the public record of why, and what it is becoming.

And the framing has not changed: **it's not about saving power, it's about reducing heat.**

## What failed — said plainly

Bard Guard's founding claim was that opposite switching pairs, boxed with a tiny guard, would cancel heat at birth inside the chip. The simulations said yes. The real hardware said no:

- **Test 3** (1,024 boxes, real FPGA design): every mode measured about **5.17 W**. No heat difference.
- **Test 4** (16,384 boxes, real card, real power meter): normal 8.8 W, checkerboard 9.0 W, checkerboard + guard 9.0 W. No heat difference the meter can see.

On real silicon, every switch flip makes its own heat, so opposite pairs do not cancel the chip's heat the way they cancel in a summed-up model. That is the founding claim failing on real hardware — past the 75–80% line.

## What survived

- **The guard works — at a different job.** On-chip surge readers in Test 4 showed big voltage dips cut hard with the guard in place (one reader: 450 million dips down to 42 million). Pairing smooths power surges. That is measured, and it stands.
- **The harvest net hid the next form.** See Evolution 1.

## Evolution 1 — the chain

Instead of dumping each switch's charge away, pour it into the next switch, and let the harvest net (as a coil) scoop up the splash. Circuit simulation (Test 5):

- Big lines (100 fF): chain **−26%** heat; chain + coil net **−46%**.
- Small loads (10 fF): the chain makes it **hotter** (+104%) — the pouring gates cost more than they save.
- Break-even is about **26 fF** per switch — roughly 130 µm of wire. The chain belongs on big lines only: long wires, buses, clock lines, memory lines, pins. Not on ordinary logic.

## Evolution 2 — Storm Bard

If the heat can't be cancelled inside the chip, take it away at the surface — organized. Bard Guard's planned double stack (two tiled layers, air channels between the tiles) becomes **Storm Bard**:

- Channels **angled** like turbine blades, upper layer **offset** about half a tile, so rising hot air leaves with a spin — a rotating updraft above the stack that exhausts faster and scrubs the surface.
- A second door: **phased rotation** — the hot spot chases in a circle across the tiles, at a speed air can follow.

The physics, honestly: there is no air inside the silicon, so this lives at board level, not inside the die. Vortex cooling of surfaces is known physics; using the chip's own phased switching pattern as the pump that organizes the swirl is the part we have not found anyone else doing. A deeper prior-art sweep is still owed, and we will say so until it's done.

## The new tests (running now)

- **Test 6 — chain tuning:** pour switches sized per load, hunting a lower break-even than 26 fF.
- **Test 7 — storm airflow:** simulated airflow over the stack — straight channels vs 20° vs 35° vs 50° vs angled + offset, and fin material (copper vs plastic), scored on temperature.
- **Test 8 — net geometry:** the harvest net as a real structure — tight, medium and wide gaps; coil, spiral, grid, hex and radial patterns; trace width and material; and two nets stacked at different pitches.

Results will be added to RESULTS.md as they land — good or bad, same as always. After the simulations: a real airflow bench (heater plate, printed stacks, smoke, temperature probe), net patterns as real circuit boards, and a test chip on an open silicon shuttle.

## Pulse Interactive Lab (PIL)

Storm Bard is the first citizen of HPI's new R&D lab, the **Pulse Interactive Lab**: a place to build real 3D virtual hardware and run tests and simulations on it, held to **HPI's 85% accuracy mark** — a virtual result only counts if it matches the real thing at least 85%.

---

*Bard Guard and Storm Bard are open source: CERN-OHL-S-2.0 (hardware), GPL-3.0 (code), CC BY-SA 4.0 (docs). Not patented — for everybody.*
