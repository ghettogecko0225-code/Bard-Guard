#!/bin/bash
# Build + run the Bard Guard RTL simulation (Icarus Verilog), then analyse.
# Outputs: results.csv, wave.csv, power_compare.png, timing.png (in this dir).
set -e
cd "$(dirname "$0")"
iverilog -o sim.vvp bard_guard_box.v bard_guard_top.v bard_guard_tb.v
vvp sim.vvp
python3 analyze.py

echo "=== regs testbench ==="
iverilog -o regs_tb.vvp bard_guard_regs.v bard_guard_regs_tb.v
vvp regs_tb.vvp
