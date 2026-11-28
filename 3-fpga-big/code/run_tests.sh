#!/bin/bash
# ============================================================================
# Bard Guard step 4 -- the test sequence on the loaded AFI (slot 0).
# Hive Pulse Interactive, 2026-11-28. Called by run_big.sh after the AFI is
# loaded. Usage: run_tests.sh <bg_tool binary> <results dir>
#
# Every window: soft reset, set knobs, run, and every 30 s read the card's
# power meter (full fpga-describe-local-image -S 0 -C text, = the -M metrics
# then clear so the next Average/Max cover only the next slot), all 4 surge
# readers (stats reset every slot), and the hardware counters (checked).
#
#   1. calibrate surge readers (boxes off)
#   2. boxes off, 2 min
#   3. main: baseline / checkerboard / guard, 10 min each, all boxes,
#      speed every clock, full drift, guard default (2)
#   4. sweeps, 1 min each:
#        speed 1/2/4/8 x 3 modes; drift none/half/full x 3 modes;
#        guard loose/default/tight (4/2/1, guard mode);
#        boxes on 25/50/100% x 3 modes
#   5. extras, 1 min each: near/far (only group 0 = bottom die, only
#      group 2 = top die) x 3 modes; step3-style drift generator x 3 modes;
#      boxes off again, 1 min (end-of-run idle check)
# Exit: 0 all fine, 3 = finished but some counter check failed, other = hard
# failure (the driver ships whatever is in the results dir anyway).
# ============================================================================
set -uo pipefail
TOOL="$1"
RES="$2"
mkdir -p "$RES"
OUT="$RES/readings.jsonl"
MAIN_SECS=${MAIN_SECS:-600}
OFF_SECS=${OFF_SECS:-120}
SWEEP_SECS=${SWEEP_SECS:-60}
SLOT=${SLOT:-30}
# drift generator for main runs + sweeps: 0 = steps once per period (quiet),
# 1 = steps every clock like step 3. The step3-style set is run as an extra.
MAIN_LEGACY=${MAIN_LEGACY:-0}
CHECK_FAILS=0

ts() { date -u +%Y-%m-%dT%H:%M:%SZ; }

# label mode speed drift guard groups legacy seconds
win() {
  echo "[$(ts)] window $1: mode=$2 speed=$3 drift=$4 guard=$5 groups=$6 legacy=$7 ${8}s"
  "$TOOL" window "$1" "$2" "$3" "$4" "$5" "$6" "$7" "$8" "$SLOT" "$OUT"
  local rc=$?
  if [ $rc -eq 3 ]; then
    echo "[$(ts)] COUNTER CHECK FAILED in window $1 (continuing, flagged in summary)"
    CHECK_FAILS=$((CHECK_FAILS + 1))
  elif [ $rc -ne 0 ]; then
    echo "[$(ts)] FATAL: bg_tool window $1 exited $rc"
    exit $rc
  fi
  echo "[$(ts)] heartbeat: window $1 done"
}

echo "[$(ts)] === test sequence start ==="
"$TOOL" info | tee "$RES/info.json" || { echo "FATAL: bg_tool info failed"; exit 2; }
fpga-describe-local-image -S 0 -M > "$RES/meter_at_start.txt" 2>&1
NBOX=$(python3 -c "import json;print(json.load(open('$RES/info.json'))['nboxes'])")
echo "[$(ts)] design has $NBOX boxes"

echo "[$(ts)] calibrating surge readers"
"$TOOL" calibrate "$RES/calibration.json" || { echo "FATAL: calibration failed"; exit 2; }

M=("baseline" "checkerboard" "guard")
L=$MAIN_LEGACY

# 2. boxes off
win off_start -1 0 2 2 15 "$L" "$OFF_SECS"

# 3. main modes
for m in 0 1 2; do win "main_${M[$m]}" $m 0 2 2 15 "$L" "$MAIN_SECS"; done

# 4. sweeps
for sp in 0 1 2 3; do for m in 0 1 2; do
  win "speed_div$((1 << sp))_${M[$m]}" $m $sp 2 2 15 "$L" "$SWEEP_SECS"; done; done
DN=("none" "half" "full")
for d in 0 1 2; do for m in 0 1 2; do
  win "drift_${DN[$d]}_${M[$m]}" $m 0 $d 2 15 "$L" "$SWEEP_SECS"; done; done
win guard_loose4_guard   2 0 2 4 15 "$L" "$SWEEP_SECS"
win guard_default2_guard 2 0 2 2 15 "$L" "$SWEEP_SECS"
win guard_tight1_guard   2 0 2 1 15 "$L" "$SWEEP_SECS"
for g in 1 3 15; do
  case $g in 1) P=25;; 3) P=50;; 15) P=100;; esac
  for m in 0 1 2; do win "boxes${P}_${M[$m]}" $m 0 2 2 $g "$L" "$SWEEP_SECS"; done
done

# 5. extras
for m in 0 1 2; do win "near_far_group0_bottom_${M[$m]}" $m 0 2 2 1 "$L" "$SWEEP_SECS"; done
for m in 0 1 2; do win "near_far_group2_top_${M[$m]}"    $m 0 2 2 4 "$L" "$SWEEP_SECS"; done
for m in 0 1 2; do win "step3style_${M[$m]}" $m 0 2 2 15 1 "$SWEEP_SECS"; done
win off_end -1 0 2 2 15 "$L" "$SWEEP_SECS"

fpga-describe-local-image -S 0 -M > "$RES/meter_at_end.txt" 2>&1
echo "[$(ts)] === test sequence done, counter-check failures: $CHECK_FAILS ==="
echo "$CHECK_FAILS" > "$RES/counter_check_failures.txt"
[ "$CHECK_FAILS" -eq 0 ] || exit 3
exit 0
