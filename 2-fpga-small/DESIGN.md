# Bard Guard — FPGA Design (Step 3), built 2026-11-20

Real Verilog RTL — the first actual hardware design for Bard Guard, not a
Python model. Written for Kevin Neely / Hive Pulse Interactive.

## The files

All in `~/workspace/bard-guard/step3/rtl/`:

| File | What it is |
|---|---|
| `bard_guard_box.v` | One box: two switches + one tiny guard |
| `bard_guard_top.v` | The tiled array: N boxes in parallel (default 64, tested at 32) |
| `bard_guard_tb.v` | Testbench: runs all three modes, writes the numbers out |
| `analyze.py` | Turns the numbers into mean power per mode + checks every edge |
| `run_sim.sh` | One command: build + simulate + analyse |
| `results.csv`, `wave.csv` | Raw sim output (19,104 rows + waveforms) |
| `power_compare.png`, `timing.png` | The two pictures |

Plain synthesizable Verilog — no testbench tricks inside the design files —
so the same RTL goes into Vivado for the F2 build and into a small local
board flow.

## How it works (plain language)

Each box is two switches, A (Black) and B (White), plus a guard.

- A **phase counter** ticks 0–255, over and over. Switch A is high for the
  first half of each count, low for the second half. One full count is one
  "period".
- **Drift:** a small random-number circuit (an LFSR — a shift register that
  spits out pseudo-random bits) picks a new phase error every period,
  0–20 steps. 1 step = 0.0245 radians, so 20 steps ≈ 0.5 rad — exactly
  the drift range the 1M-box sim used. Each box has its own LFSR seed, so
  the boxes drift independently, like the sim.
- **Baseline mode:** B follows A, shifted by the drift. The two switches
  fire together (in phase). Power = 2·cos²(drift/2).
- **Checkerboard mode:** B is flipped 180° from A, shifted by the drift.
  When A fires up, B fires down — the currents cancel. Power =
  2·sin²(drift/2).
- **Guard mode:** same as checkerboard, but a tiny comparator + mux clamps
  the drift to 2 steps (≈0.05 rad) before it reaches B. The guard also
  reports every period it had to correct, so its own activity — its
  overhead — can be measured separately. That matters, because the sim
  assumed the guard costs 10% and that assumption is what made the
  wall-powered guard worse than checkerboard alone.

The top module tiles the boxes and counts, for the whole array: total
switch edges, total guard corrections, and each box's drift this period.
Those counters are the readout a real hardware run uses.

## What the simulation proved (2026-11-20)

Simulated with Icarus Verilog: 32 boxes × 200 periods × 3 modes.

Mean power per box, normalized sim units — **RTL vs the 1M-box Python sim:**

| Mode | RTL sim | 1M-box sim | Difference |
|---|---|---|---|
| Baseline | 1.95987 | 1.95885 | +0.00102 |
| Checkerboard (no guard) | 0.04013 | 0.04115 | −0.00102 |
| Guard, wall-powered | 0.20110 | 0.20117 | −0.00007 |
| Guard, net-powered | 0.00110 | 0.00117 | −0.00007 |

The RTL reproduces the sim to three decimal places. Edge counts are exact
(6,400 switch edges per mode = 32 boxes × 200 periods). The edge check
passed 6/6: every switch edge in the recorded waveforms landed exactly
where the drift register said it should. The guard had to correct the
drift in 85.1% of box-periods — it is doing real work, not sitting idle.

## Honest limits — read this before the next step

- **These are still sim units, not watts.** The RTL proves the logic does
  what the model says. Real watts only come from running it on real
  silicon.
- **The guard's real power overhead is still unknown.** The sim assumed
  10% (0.20 units). The RTL models the guard's *function* (clamp the
  phase error), not its transistors — in real gates it is a tiny phase
  inverter + wire, ~2 transistors. What it actually draws is exactly
  what the hardware run has to measure.
- **No F2 instance was launched, no money spent.** This was all local
  simulation. The quota is approved (64 vCPUs, checked 2026-11-20), so
  the F2 route is unblocked on capacity whenever it is wanted.

## What's next (nothing launched yet)

1. **Host wrapper (thin, after the core checks out):** the AWS F2 shell
   talks to a design over AXI-Lite registers; a local board uses pins.
   The core above does not care which — the wrapper is a separate small
   file per target.
2. **The measurement call, still open:** F2 with Vivado's power *estimate*,
   a small local board + USB meter for direct metered watts, or both in
   order. That call decides what "real watts" means in the next update.
3. **Then:** synthesis → AFI (F2) or bitstream (local board) → run all
   three modes on hardware → measure → save results to S3, same as the
   sim results.

## Host wrapper (F2) -- built 2026-11-20

The core is wrapped for the AWS F2 Small Shell (0x10212415) so the host
can set the mode, run it, and read the counters back.

* `rtl/bard_guard_regs.v` -- AXI-Lite slave (the shell's OCL interface,
  AppPF BAR0), plain Verilog, one outstanding transaction. Register map:
  0x00 CONTROL (run / mode / soft reset), 0x04 STATUS, 0x08-0x1C the
  three 64-bit counters (lo/hi), 0x20 PERIODS, 0x24 NBOXES, 0x28 ID
  ("BGRD"). Writes to read-only addresses are ignored but ACKed OKAY.
  Unit-tested by `rtl/bard_guard_regs_tb.v` (ID, NBOXES, counter
  pass-through, CONTROL readback, RO-write ignored, period counting,
  soft-reset pulse + run stop + periods clear, AW/W in both orders).
* `rtl/cl_bard_guard.sv` -- the HDK Custom Logic top. Built on AWS's
  CL_TEMPLATE (branch f2): every unused interface (PCIM, PCIS, SDA,
  DDR stats, interrupts, Virtual JTAG, HBM, PCIe) is tied off exactly
  as the template does, and sh_ddr is instantiated with EN_DDR=0.
  The two differences from the template: the OCL section is implemented
  (wires to bard_guard_regs) and the core is instantiated (default
  NBOXES=1024). Device ID 0xF0B6 (vendor 0x1D0F, in the valid
  0xF000-0xF0FF range). LED 0 shows "core running".
  This file is SystemVerilog and is built by Vivado in the HDK; it is
  NOT compiled by Icarus locally. The behavioural parts are plain
  Verilog and are unit-tested; this file is a thin integration layer
  over AWS's own template.
* `rtl/bard_guard_top.v` counters widened to 64-bit: at 125 MHz with
  1024 boxes the edge counters pass 2^32 in under 3 minutes.
* `hdk/` holds the reference copies pulled from aws/aws-fpga branch f2:
  cl_ports.vh (the shell-CL interface), CL_TEMPLATE.sv and its defines.

## F2 build plan (next)

On the build machine (FPGA Developer AMI 1.19.2, Ubuntu 24.04,
ami-017bd23ff95264395, Vivado 2025.2 -- or 1.19.3 Rocky):
1. Clone the HDK (branch f2), run hdk_setup.sh.
2. Copy the CL into hdk/cl/examples as a new example (create_new_cl.py
   pattern), with cl_bard_guard.sv + bard_guard_*.v + the defines.
3. Build the DCP with the HDK build script (aws_build_dcp_from_cl.sh).
4. `aws ec2 create-fpga-image` from the DCP (S3) -> AFI + AGFI.
5. Load it on an f2.6xlarge (fpga-load-local-image) and run the three
   modes via fpga-pci peek/poke, reading the counters back.
6. Route A (F2 estimate): Vivado report_power on the implemented
   design, per mode. Route B (virtual meter): SAIF-based report_power
   driven by the design's real switching activity from simulation
   (XSim), per mode. Both are estimates -- a true metered reading
   needs a physical board, which Kevin does not have; that is labelled
   honestly wherever the numbers appear.
