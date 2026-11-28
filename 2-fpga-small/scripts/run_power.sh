#!/bin/bash
# ============================================================================
# Bard Guard -- power phases (called by run_build_f2.sh, step 6).
# Route A (F2 estimate): Vivado report_power, vectorless (default activity),
#   on the implemented (post-route) design. One number: what the design as
#   built draws.
# Route B (virtual meter): for each mode, run the core in Vivado XSim and
#   dump a SAIF file of its REAL switching activity, then report_power with
#   that SAIF on the same implemented design. One number per mode.
#
# HONEST LABEL: both routes are Vivado estimates, not a physical meter
# reading. A true metered reading needs a physical board, which Kevin does
# not have. Route B is the activity-accurate one (real toggle rates from
# the design itself, mode by mode); Route A is the default-activity
# estimate for the design as built. The SAIF annotation coverage is
# recorded from the report_power log so we know how much of the SAIF
# Vivado actually matched to the implemented netlist.
#
# Usage: run_power.sh <CL_DIR>
# Writes power_results.json in the current dir and uploads it to S3.
# Exits 0 if Route A produced a number; Route B is best-effort per mode.
# ============================================================================
set -u
BUCKET=YOUR-S3-BUCKET
CL_DIR=${1:?usage: run_power.sh <CL_DIR>}
PWORK=/root/bard_guard/power
mkdir -p "$PWORK"
cd "$PWORK" || exit 1

cp /root/bard_guard/rtl/bard_guard_box.v /root/bard_guard/rtl/bard_guard_top.v . 2>/dev/null
cp /root/bard_guard/code/saif_tb.v . 2>/dev/null

echo "=== POWER start $(date -u) ==="

# ---- find the post-route DCP ----
# The post-route file is named *.post_route.dcp (or *.post_route.VIOLATED.dcp
# when timing fails). The old glob "*routed*" never matched it ("post_route"
# has no "routed" substring), and the alphabetical fallback picked the
# post_synth DCP instead -- that is why attempt 6 ran Route A on the wrong
# checkpoint. Prefer post_route explicitly; fall back to newest by TIME.
DCP=$(find "$CL_DIR/build" -name "*post_route*.dcp" 2>/dev/null | head -1)
[ -n "$DCP" ] || DCP=$(find "$CL_DIR/build/checkpoints" -name "*.dcp" 2>/dev/null -printf '%T@ %p\n' | sort -rn | head -1 | cut -d' ' -f2-)
[ -n "$DCP" ] || DCP=$(find "$CL_DIR/build" -name "*.dcp" 2>/dev/null -printf '%T@ %p\n' | sort -rn | head -1 | cut -d' ' -f2-)
echo "DCP: $DCP"
[ -n "$DCP" ] || { echo "POWER FAILED: no DCP found"; exit 1; }

parse_power() { # $1 = report file -> prints watts or "null"
    local v
    v=$(grep -i "Total On-Chip Power" "$1" 2>/dev/null | head -1 | grep -oE '[0-9]+(\.[0-9]+)?' | head -1)
    if [ -n "$v" ]; then echo "$v"; else echo "null"; fi
}

# ---- Route A: vectorless ----
cat > route_a.tcl <<EOF
open_checkpoint $DCP
report_power -file $PWORK/route_a_power.txt
close_design
quit
EOF
vivado -mode batch -source route_a.tcl > route_a.log 2>&1
ROUTE_A=$(parse_power route_a_power.txt)
echo "Route A (vectorless) total on-chip power: ${ROUTE_A} W"
aws s3 cp route_a_power.txt "s3://$BUCKET/step3/results/route_a_power.txt" 2>/dev/null || true

# ---- Route B: SAIF per mode ----
# DIAGNOSIS 2026-11-20 (attempt 8 post-mortem): the script called
# open_saif -> run -> close_saif but NEVER called log_saif, so no
# signal was ever registered for dumping. Per AMD UG900 "Generating
# SAIF Dumping" (docs.amd.com/r/2021.2-English/ug900-vivado-logic-
# simulation/Generating-SAIF-Dumping) the required sequence is:
#   open_saif <file>
#   log_saif [get_objects -r *]     <- the missing step
#   run ...
#   close_saif
# open_saif takes ONLY a filename -- there is no -scope argument
# (scope is an xsim.simulate.saif_scope project setting, not an
# open_saif flag). That explains all three failures exactly:
#   attempt 6, no scope: open_saif ok, nothing logged -> 256-byte
#     header-only SAIF with an empty (DESIGN).
#   attempt 7, -scope /saif_tb/dut: invalid open_saif argument ->
#     0-byte SAIFs.
#   attempt 8, all three scope forms: same -- the no-scope form again
#     gave the 256-byte header-only file, the -scope forms 0 bytes.
# Fix: one xsim run per mode, no scope guessing, log_saif added.
# xsim logs + SAIFs are now ALWAYS uploaded to S3, even when empty,
# so a future failure leaves evidence instead of silence.
# KNOWN NEXT RISK: the SAIF hierarchy will be saif_tb/dut/... while
# the implemented design is cl_bard_guard/CORE/... -- report_power
# matches SAIF nets to the netlist by hierarchy, so annotation
# coverage (recorded below from the report log) may be low even with
# a good SAIF. If it is, the follow-up is a SAIF hierarchy remap,
# not another scope guess.
# Compile the sim once.
xvlog --sv saif_tb.v bard_guard_box.v bard_guard_top.v > xvlog.log 2>&1 || { echo "POWER: xvlog failed"; cat xvlog.log | tail -20; }
xelab -debug typical -top saif_tb -snapshot saif_sim > xelab.log 2>&1 || { echo "POWER: xelab failed"; cat xelab.log | tail -20; }

MODE_NAMES="baseline checkerboard guard"
declare -a ROUTE_B_ENTRIES
i=0
for MODE_NAME in $MODE_NAMES; do
    echo "--- Route B mode $i ($MODE_NAME) ---"
    cat > saif_run.tcl <<EOF
open_saif mode${i}.saif
log_saif [get_objects -r *]
run 200us
close_saif
quit
EOF
    rm -f "mode${i}.saif"
    xsim saif_sim -testplusarg MODE=$i -t saif_run.tcl > xsim_mode${i}.log 2>&1 || echo "POWER: xsim mode $i failed (see log)"
    SAIF_BYTES=$(stat -c%s "mode${i}.saif" 2>/dev/null || echo 0)
    echo "SAIF mode $i size: ${SAIF_BYTES} bytes"
    # Always keep the evidence, usable SAIF or not.
    aws s3 cp "xsim_mode${i}.log" "s3://$BUCKET/step3/results/xsim_mode${i}.log" 2>/dev/null || true
    aws s3 cp "mode${i}.saif" "s3://$BUCKET/step3/results/mode${i}.saif" 2>/dev/null || true
    if [ "$SAIF_BYTES" -gt 1024 ]; then
        SAIF_OK=1
    else
        SAIF_OK=0
    fi
    if [ "$SAIF_OK" -eq 1 ]; then
        cat > route_b.tcl <<EOF
open_checkpoint $DCP
report_power -saif $PWORK/mode${i}.saif -file $PWORK/route_b_power_mode${i}.txt
close_design
quit
EOF
        vivado -mode batch -source route_b.tcl > route_b_mode${i}.log 2>&1
        P=$(parse_power route_b_power_mode${i}.txt)
        COV=$(grep -i "SAIF.*annotat\|annotation" route_b_power_mode${i}.txt 2>/dev/null | head -1)
        echo "Route B mode $i ($MODE_NAME): ${P} W  [${COV}]"
        aws s3 cp route_b_power_mode${i}.txt "s3://$BUCKET/step3/results/route_b_power_mode${i}.txt" 2>/dev/null || true
    else
        P="null"
        echo "Route B mode $i ($MODE_NAME): no usable SAIF (<= 1 KB)"
        tail -5 "xsim_mode${i}.log" 2>/dev/null
    fi
    ROUTE_B_ENTRIES+=("    {\"mode\": $i, \"name\": \"$MODE_NAME\", \"watts\": $P}")
    i=$((i+1))
done

# ---- write results (valid JSON: real newlines, comma only between entries) ----
{
  echo "{"
  echo "  \"route_a_vectorless_watts\": $ROUTE_A,"
  echo "  \"route_b_saif_watts\": ["
  n=${#ROUTE_B_ENTRIES[@]}
  for ((j=0; j<n; j++)); do
    if [ $j -lt $((n-1)) ]; then
      printf '%s,\n' "${ROUTE_B_ENTRIES[$j]}"
    else
      printf '%s\n' "${ROUTE_B_ENTRIES[$j]}"
    fi
  done
  echo "  ],"
  echo "  \"note\": \"Both routes are Vivado report_power estimates on the implemented F2 design, not a physical meter reading. Route B uses the design's real switching activity (SAIF) per mode; Route A uses default activity. A true metered reading needs a physical board.\""
  echo "}"
} > power_results.json
cat power_results.json
aws s3 cp power_results.json "s3://$BUCKET/step3/results/power_results.json" || echo "POWER: results upload failed"
echo "=== POWER done $(date -u) ==="

# Exit 0 if Route A produced a number.
[ "$ROUTE_A" != "null" ] && [ -n "$ROUTE_A" ]
