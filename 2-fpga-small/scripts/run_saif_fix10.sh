#!/bin/bash
# ============================================================================
# Bard Guard -- SAIF fix10: funcsim the WHOLE built CL and drive it through
# its own control registers (OCL AXI-Lite), Kevin go 2026-11-27 17:30 MST.
# fix9b proved the built CORE boundary is scrambled (1,672 synthesis pins),
# so this records from WRAPPER/CL, whose boundary is the AWS shell partition.
# (Header below is history from fix6.)
# ---------------------------------------------------------------------------
# Kevin approved 2026-11-26 08:28 MST ("Yes, fix the names and re-run
# the heat check") after inspect-3 proved the real DCP net names.
#
# Problem: fix5 matched 0% (26/45,325) even with the exact net names
# from the inspect-3 dumps. Local net-for-net comparison proved why:
# 0 of the SAIF's 1,350 CORE-level nets exist in the DCP's full CORE net
# list -- after synthesis/place/route the RTL names are gone (registers
# renamed/merged: a_edges, AR, D, Q...). No renaming of an RTL SAIF can
# ever match. The only SAIF whose names are the DCP's names by
# construction is one recorded from the routed netlist itself.
#
# Fix: Vivado writes the routed CORE as a functional-simulation netlist
# (write_verilog -mode funcsim -cell WRAPPER/CL/CORE), we simulate THAT
# in xsim per mode and dump its SAIF, then re-root the SAIF at
# WRAPPER/CL/CORE with restructure_saif_fix10.py -- no renames at all.
# The SAIF covers all 1,024 boxes (the netlist IS the 1,024-box design)
# at the real 250 MHz clock.
#
# OPEN RISK: funcsim compile/sim of a 45k-net netlist may be slow or
# heavy in xsim; the driver fails loud if any step errors. If coverage
# is still <5%, the next step is to dump the full DCP net list and
# compare net-for-net -- not another rename guess.
#
# This script:
#   1. Reuses attempt 8's post-route DCP from the S3 tarball (power-only,
#      no new build, no new AFI). If the DCP is not usable, FAILS LOUD.
#   2. Downloads restructure_saif_fix10.py + the ORIGINAL mode{0,1,2}.saif,
#      re-roots each SAIF at WRAPPER/CL/CORE, uploads them.
#   3. Per mode: open DCP, read_saif <restructured>, report_power, record
#      the annotation coverage. FAILS LOUD if annotation is <5% or if
#      read_saif errors (checks for real ^ERROR: lines).
#      Also runs Route A (vectorless).
#   4. Writes power_results.json (valid JSON) and uploads it + the
#      reports + logs to S3 step3/results/.
#
# HONEST LABEL: both routes are Vivado report_power estimates on the
# implemented F2 design, not a physical meter reading. The watts ARE the
# heat (power dissipated = heat produced). Route B is the per-mode heat:
# baseline vs checkerboard vs guard.
# ============================================================================
set -u
export HOME="${HOME:-/root}"
BUCKET=YOUR-S3-BUCKET
WORK=/root/bard_guard
LOG=/root/run_saif_fix10.log
exec > "$LOG" 2>&1

ship_log() { aws s3 cp "$LOG" "s3://$BUCKET/step3/run_saif_fix10.log" 2>/dev/null || true; }
trap ship_log EXIT

# Hard shutdown timer: 5 hours, in case anything hangs.
(sleep 18000; /sbin/shutdown -h now) &
TIMER_PID=$!

fail() { echo "SAIF FIX10 FAILED: $1"; ship_log; kill $TIMER_PID 2>/dev/null; /sbin/shutdown -h now; exit 1; }

echo "=== SAIF FIX10 start $(date -u) ==="

# ---- Step 0: prove S3 access ----
echo "STEP 0 sts + bucket ls"
aws sts get-caller-identity || fail "sts failed"
aws s3 ls "s3://$BUCKET/step3/" || fail "bucket ls failed"
echo "STEP 0 DONE"

# ---- Step 1: source Vivado ----
echo "STEP 1 enable Vivado"
VIVADO_SETTINGS=""
for cand in /opt/Xilinx/Vivado/*/settings64.sh /tools/Xilinx/Vivado/*/settings64.sh; do
    [ -f "$cand" ] && { VIVADO_SETTINGS="$cand"; break; }
done
if [ -z "$VIVADO_SETTINGS" ]; then
    VIVADO_SETTINGS=$(find /opt /tools /usr/local -maxdepth 5 -name settings64.sh -path "*Vivado*" 2>/dev/null | head -1)
fi
if [ -n "$VIVADO_SETTINGS" ]; then
    echo "sourcing Vivado settings: $VIVADO_SETTINGS"
    set +u
    # shellcheck disable=SC1090
    source "$VIVADO_SETTINGS"
    set -u
fi
which vivado || fail "vivado not found on PATH even after sourcing settings64.sh"
which python3 || fail "python3 not found"
echo "STEP 1 DONE"
ship_log

# ---- Step 2: DCP from tarball ----
echo "STEP 2 download + extract attempt-8 tarball"
mkdir -p "$WORK/fix6"
ok=0; for attempt in 1 2 3; do aws s3 cp "s3://$BUCKET/${TAR_KEY:-step3/afi/bard-guard.tar}" "$WORK/fix6/bard-guard.tar" && { ok=1; break; }; echo "tarball download attempt $attempt failed; retry in 30s"; sleep 30; done
[ $ok = 1 ] || fail "tarball download failed (3 tries)"
cd "$WORK/fix6" || fail "cd fix6 failed"
tar -tf bard-guard.tar | head -20
tar -xf bard-guard.tar || fail "tar extract failed"
DCP_CANDIDATES=$(find . -name "*.dcp" 2>/dev/null)
echo "DCP candidates: $DCP_CANDIDATES"
[ -n "$DCP_CANDIDATES" ] || fail "no .dcp file in tarball"

PWORK="$WORK/fix6/power"
mkdir -p "$PWORK"
USABLE_DCP=""
for cand in $DCP_CANDIDATES; do
    echo "testing DCP: $cand ($(stat -c%s "$cand" 2>/dev/null || echo ?) bytes)"
    cat > test_dcp.tcl <<EOF
open_checkpoint $PWD/$cand
close_design
quit
EOF
    if vivado -mode batch -source test_dcp.tcl > test_dcp.log 2>&1; then
        if grep -qi "ERROR" test_dcp.log; then
            echo "DCP $cand opened but log has ERROR lines -- not usable"
            tail -5 test_dcp.log
        else
            USABLE_DCP="$PWD/$cand"
            echo "Usable DCP: $USABLE_DCP"
            break
        fi
    else
        echo "DCP $cand did NOT open in Vivado"
        tail -5 test_dcp.log
    fi
done
[ -n "$USABLE_DCP" ] || fail "no usable (openable) DCP in tarball"
echo "STEP 2 DONE: DCP=$USABLE_DCP"
ship_log

# ---- Step 3: download + restructure SAIFs ----
echo "STEP 3 funcsim netlist + per-mode SAIFs"
cd "$PWORK" || fail "cd PWORK failed"
aws s3 cp "s3://$BUCKET/step3/code/restructure_saif_fix10.py" "restructure_saif_fix10.py" || fail "restructure_saif_fix10.py download failed"
aws s3 cp "s3://$BUCKET/step3/code/gen_tb_fix10.py" "gen_tb_fix10.py" || fail "gen_tb_fix10.py download failed"
cat > write_funcsim.tcl <<EOF
open_checkpoint $USABLE_DCP
write_verilog -mode funcsim -cell [get_cells WRAPPER/CL] -file $PWORK/core_funcsim.v
set mf [open $PWORK/cl_module.txt w]
puts \$mf [get_property REF_NAME [get_cells WRAPPER/CL]]
close \$mf
set fp [open $PWORK/core_pins.txt w]
foreach p [get_pins -of_objects [get_cells WRAPPER/CL]] { puts \$fp "[get_property REF_PIN_NAME \$p] [get_property DIRECTION \$p]" }
close \$fp
close_design
quit
EOF
vivado -mode batch -source write_funcsim.tcl > write_funcsim.log 2>&1 || { tail -20 write_funcsim.log; fail "write_verilog funcsim failed"; }
grep -q "^ERROR:" write_funcsim.log && { grep "^ERROR:" write_funcsim.log | head -5; fail "write_verilog funcsim errored"; }
[ -s core_funcsim.v ] || fail "core_funcsim.v missing or empty"
echo "funcsim netlist: $(stat -c%s core_funcsim.v) bytes, module: $(grep -m1 '^module' core_funcsim.v)"
if grep -q "pragma protect begin_protected" core_funcsim.v; then echo "NOTE: core_funcsim.v is ENCRYPTED (pragma protect block, $(grep -c '^module' core_funcsim.v) plaintext module(s) -- only glbl); bard_guard_top lives inside the encrypted block and only xsim decryption can see it"; fi
aws s3 cp core_funcsim.v "s3://$BUCKET/step3/results/core_funcsim.v" || true
aws s3 cp write_funcsim.log "s3://$BUCKET/step3/results/write_funcsim_fix10.log" || true
[ -s core_pins.txt ] || fail "core_pins.txt missing or empty"
[ -s cl_module.txt ] || fail "cl_module.txt missing"
CL_MODULE=$(head -1 cl_module.txt | tr -d "[:space:]")
echo "built CL module: $CL_MODULE, pins: $(wc -l < core_pins.txt)"
aws s3 cp core_pins.txt "s3://$BUCKET/step3/results/cl_pins_fix10.txt" || true
python3 gen_tb_fix10.py core_pins.txt "$CL_MODULE" saif_tb_funcsim.v > gen_tb.log 2>&1; GEN_RC=$?
cat gen_tb.log
aws s3 cp gen_tb.log "s3://$BUCKET/step3/results/gen_tb_fix10.log" || true
[ "$GEN_RC" -eq 0 ] || fail "CL boundary not clean -- testbench could not be wired to the built CL's ports (see cl_pins_fix10.txt)"
aws s3 cp saif_tb_funcsim.v "s3://$BUCKET/step3/results/saif_tb_funcsim_fix10.v" || true
VIVADO_BIN=$(which vivado)
GLBL=""
for cand in "$(dirname "$VIVADO_BIN")/../data/verilog/src/glbl.v" /opt/Xilinx/Vivado/*/data/verilog/src/glbl.v /tools/Xilinx/Vivado/*/data/verilog/src/glbl.v; do
    [ -f "$cand" ] && { GLBL="$cand"; break; }
done
echo "glbl.v: ${GLBL:-not found (continuing without it)}"
echo "SIM: compiling funcsim netlist + testbench"
echo "XELAB: netlist already contains glbl (ifndef-guarded), so glbl.v is NOT passed separately"
xvlog core_funcsim.v saif_tb_funcsim.v > xvlog.log 2>&1 || { echo "--- full xvlog.log ---"; cat xvlog.log; aws s3 cp xvlog.log "s3://$BUCKET/step3/results/xvlog_fix10.log" || true; fail "xvlog funcsim failed"; }
aws s3 cp xvlog.log "s3://$BUCKET/step3/results/xvlog_fix10.log" || true
xelab -debug typical -L unisims_ver -top saif_tb_funcsim -top glbl -snapshot funcsim_sim -v 1 > xelab.log 2>&1 || { echo "--- full xelab.log ---"; cat xelab.log; aws s3 cp xelab.log "s3://$BUCKET/step3/results/xelab_fix10.log" || true; fail "xelab funcsim failed"; }
aws s3 cp xelab.log "s3://$BUCKET/step3/results/xelab_fix10.log" || true
for i in 0 1 2; do
    cat > saif_run.tcl <<EOF
run 1us
open_saif mode${i}.saif
log_saif [get_objects -r *]
run 100us
close_saif
run all
quit
EOF
    xsim funcsim_sim -testplusarg MODE=$i -t saif_run.tcl > xsim_mode${i}.log 2>&1 || { tail -20 xsim_mode${i}.log; fail "xsim funcsim mode $i failed"; }
    grep "TB_" xsim_mode${i}.log
    aws s3 cp xsim_mode${i}.log "s3://$BUCKET/step3/results/xsim_fix10_mode${i}.log" || true
    grep -q "TB_CHECK_FAIL" xsim_mode${i}.log && fail "mode $i: testbench check failed (see xsim_fix10_mode${i}.log)"
    grep -q "TB_CHECK_OK mode=$i" xsim_mode${i}.log || fail "mode $i: testbench never confirmed the design ran (no TB_CHECK_OK)"
    SZ=$(stat -c%s "mode${i}.saif" 2>/dev/null || echo 0)
    echo "mode${i}.saif (funcsim, 1024 boxes) written: ${SZ} bytes"
    [ "$SZ" -gt 100000 ] || fail "mode${i}.saif too small (${SZ} bytes)"
    aws s3 cp "mode${i}.saif" "s3://$BUCKET/step3/results/mode${i}_funcsim.saif" || true
    python3 restructure_saif_fix10.py "mode${i}.saif" "mode${i}_fix6.saif" || fail "restructure mode${i} failed"
    aws s3 cp "mode${i}_fix6.saif" "s3://$BUCKET/step3/results/mode${i}_fix6.saif" || echo "restructured SAIF mode${i} upload failed (continuing)"
done
echo "STEP 3 DONE"
ship_log

# ---- Step 4: Route A + Route B (read_saif restructured, no -instance) ----
parse_power() { # $1 = report file -> prints watts or "null"
    local v
    v=$(grep -i "Total On-Chip Power" "$1" 2>/dev/null | head -1 | grep -oE '[0-9]+(\.[0-9]+)?' | head -1)
    if [ -n "$v" ]; then echo "$v"; else echo "null"; fi
}

echo "=== POWER start $(date -u) ==="
echo "DCP: $USABLE_DCP"

# Route A: vectorless
cat > route_a.tcl <<EOF
open_checkpoint $USABLE_DCP
report_power -file $PWORK/route_a_fix6_power.txt
close_design
quit
EOF
vivado -mode batch -source route_a.tcl > route_a.log 2>&1
ROUTE_A=$(parse_power route_a_fix6_power.txt)
echo "Route A (vectorless) total on-chip power: ${ROUTE_A} W"
aws s3 cp route_a_fix6_power.txt "s3://$BUCKET/step3/results/route_a_fix6_power.txt" 2>/dev/null || true

# Route B: read_saif (restructured, no -instance) then report_power.
# FAIL LOUD on any read_saif ERROR or 0% annotation.
MODE_NAMES="baseline checkerboard guard"
declare -a ROUTE_B_ENTRIES
i=0
for MODE_NAME in $MODE_NAMES; do
    echo "--- Route B mode $i ($MODE_NAME) ---"
    cat > route_b.tcl <<EOF
open_checkpoint $USABLE_DCP
read_saif $PWORK/mode${i}_fix6.saif
report_power -file $PWORK/route_b_fix6_power_mode${i}.txt
close_design
quit
EOF
    vivado -mode batch -source route_b.tcl > route_b_fix6_mode${i}.log 2>&1
    # Fail loud on ANY ERROR in the Vivado log (covers bad options,
    # SAIF syntax errors, missing files -- not just 0% annotation).
    if grep -q "^ERROR:" route_b_fix6_mode${i}.log 2>/dev/null; then
        echo "Route B mode $i ($MODE_NAME): Vivado log has ERROR lines:"
        grep "^ERROR:" route_b_fix6_mode${i}.log | head -5
        aws s3 cp route_b_fix6_mode${i}.log "s3://$BUCKET/step3/results/route_b_fix6_mode${i}.log" 2>/dev/null || true
        fail "mode $i ($MODE_NAME): read_saif/report_power errored. See route_b_fix6_mode${i}.log."
    fi
    P=$(parse_power route_b_fix6_power_mode${i}.txt)
    ANN=$(grep -i "annotat" route_b_fix6_mode${i}.log 2>/dev/null | head -3)
    COV=$(grep -i "Design Nets Matched" route_b_fix6_power_mode${i}.txt 2>/dev/null | head -1)
    echo "Route B mode $i ($MODE_NAME): ${P} W"
    echo "  read_saif annotation: ${ANN:-none found in log}"
    echo "  report matched: ${COV:-none found in report}"
    aws s3 cp route_b_fix6_power_mode${i}.txt "s3://$BUCKET/step3/results/route_b_fix6_power_mode${i}.txt" 2>/dev/null || echo "route_b_fix6_power_mode${i}.txt missing (report_power produced no report)"
    aws s3 cp route_b_fix6_mode${i}.log "s3://$BUCKET/step3/results/route_b_fix6_mode${i}.log" 2>/dev/null || true
    PCT=$(echo "$COV" | grep -oE '[0-9]+(\.[0-9]+)?%' | head -1 | tr -d '%')
    PCT=${PCT:-0}
    echo "  coverage percent: ${PCT}"
    if awk "BEGIN{exit !($PCT < 5)}"; then
        echo "Coverage under 5% -- dumping the real net names of box 0 and CORE for the next fix"
        cat > diag.tcl <<EOF
open_checkpoint $USABLE_DCP
set f [open "$PWORK/dcp_box0_nets.txt" w]
foreach n [get_nets -hierarchical -filter {NAME =~ "*boxes\[0\].box_i/*"}] { puts \$f \$n }
close \$f
set f [open "$PWORK/dcp_core_nets_all.txt" w]
foreach n [get_nets -hierarchical -filter {NAME =~ "WRAPPER/CL/CORE/*" && NAME !~ "*boxes*"}] { puts \$f \$n }
close \$f
quit
EOF
        vivado -mode batch -source diag.tcl > diag.log 2>&1
        for d in dcp_box0_nets.txt dcp_core_nets_all.txt diag.log; do aws s3 cp "$d" "s3://$BUCKET/step3/results/$d" 2>/dev/null || true; done
        fail "mode $i ($MODE_NAME): only ${PCT}% of nets matched -- names still do not line up. Full box-0 / CORE net lists uploaded. NOT writing misleading results."
    fi
    ROUTE_B_ENTRIES+=("    {\"mode\": $i, \"name\": \"$MODE_NAME\", \"watts\": $P}")
    i=$((i+1))
done

# ---- write results (valid JSON) ----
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
  echo "  \"note\": \"Both routes are Vivado report_power estimates on the implemented F2 design, not a physical meter reading. The watts ARE the heat (power dissipated = heat produced). Route B uses the design's real switching activity (recorded from the routed CL netlist itself, driven through its control registers, re-rooted at WRAPPER/CL with no renames, loaded with read_saif) per mode; Route A uses default activity. A true metered reading needs a physical board.\""
  echo "}"
} > power_results.json
cat power_results.json
aws s3 cp power_results.json "s3://$BUCKET/step3/results/power_results.json" || echo "POWER: results upload failed"
echo "=== POWER done $(date -u) ==="
ship_log

echo "=== SAIF FIX10 DONE $(date -u) ==="
kill $TIMER_PID 2>/dev/null || true
ship_log
/sbin/shutdown -h now
