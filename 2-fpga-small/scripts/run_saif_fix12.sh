#!/bin/bash
# Bard Guard SAIF fix12 (Kevin go 2026-11-27 22:03 MST): reuse the unlocked
# build + the 3 recordings; add one extra top folder above WRAPPER so Vivado
# lines the recording up with the design. Test on baseline (must be 20%+),
# then report per-mode heat. If it still fails, run the small name test
# (fixed headers) so we learn the accepted form. No rebuild, no simulation.
set -u
export HOME="${HOME:-/root}"
BUCKET=YOUR-S3-BUCKET
WORK=/root/bard_guard
LOG=/root/run_saif_fix12.log
exec > "$LOG" 2>&1

ship_log() { aws s3 cp "$LOG" "s3://$BUCKET/step3/run_saif_fix12.log" 2>/dev/null || true; }
trap ship_log EXIT

# Hard shutdown timer: 5 hours, in case anything hangs.
(sleep 18000; /sbin/shutdown -h now) &
TIMER_PID=$!

fail() { echo "SAIF FIX12 FAILED: $1"; ship_log; kill $TIMER_PID 2>/dev/null; /sbin/shutdown -h now; exit 1; }

echo "=== SAIF FIX12 start $(date -u) ==="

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
ok=0; for attempt in 1 2 3; do aws s3 cp "s3://$BUCKET/step3/afi_unlocked/bard-guard.tar" "$WORK/fix6/bard-guard.tar" && { ok=1; break; }; echo "tarball download attempt $attempt failed; retry in 30s"; sleep 30; done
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
ship_log
echo "STEP 2 DONE"

# ---- Step 3: get the 3 recordings + add the top folder ----
echo "STEP 3 download mode SAIFs + wrap_saif_fix12.py + gen_name_test.py"
cd "$PWORK" || fail "cd power dir failed"
aws s3 cp "s3://$BUCKET/step3/code/wrap_saif_fix12.py" . || fail "wrap script download failed"
aws s3 cp "s3://$BUCKET/step3/code/gen_name_test.py" . || fail "gen_name_test.py download failed"
for i in 0 1 2; do
  aws s3 cp "s3://$BUCKET/step3/results/mode${i}_fix6.saif" "rec_mode${i}.saif" || fail "mode $i SAIF download failed"
  ls -la "rec_mode${i}.saif"
  python3 wrap_saif_fix12.py "rec_mode${i}.saif" "m${i}" || fail "wrap mode $i failed"
done
echo "STEP 3 DONE"
ship_log

parse_power() { local v; v=$(grep -i "Total On-Chip Power" "$1" 2>/dev/null | head -1 | grep -oE '[0-9]+(\.[0-9]+)?' | head -1); if [ -n "$v" ]; then echo "$v"; else echo "null"; fi; }
parse_cov() { local c; c=$(grep -i "Design Nets Matched" "$1" 2>/dev/null | head -1 | grep -oE '[0-9]+(\.[0-9]+)?%' | head -1 | tr -d '%'); echo "${c:-0}"; }
parse_n() { grep -oE "Design nets matched = [0-9]+" "$1" 2>/dev/null | tail -1 | grep -oE '[0-9]+$' || echo "?"; }
run_one() { # $1 saif  $2 tag  $3 strip ("-" = none) -> rb_$2.txt / rb_$2.log
  local RS="read_saif $PWORK/$1"
  [ "$3" != "-" ] && RS="read_saif -strip_path $3 $PWORK/$1"
  cat > rb.tcl <<EOF
open_checkpoint $USABLE_DCP
$RS
report_power -file $PWORK/rb_$2.txt
close_design
quit
EOF
  vivado -mode batch -source rb.tcl > "rb_$2.log" 2>&1
  aws s3 cp "rb_$2.txt" "s3://$BUCKET/step3/results/fix12_rb_$2.txt" 2>/dev/null || true
  aws s3 cp "rb_$2.log" "s3://$BUCKET/step3/results/fix12_rb_$2.log" 2>/dev/null || true
  if grep -q "^ERROR:" "rb_$2.log"; then echo "  $2: Vivado ERROR:"; grep "^ERROR:" "rb_$2.log" | head -3; return 1; fi
  return 0
}

# ---- Step 4: does the top folder fix it? (baseline recording) ----
echo "=== STEP 4 layout test on baseline $(date -u) ==="
BEST=""; BESTC=-1; BESTS="-"
# tag:file-suffix:strip
for ROW in "W:W:-" "WC:WC:-" "WS:W:top" "WCS:WC:top"; do
  T=${ROW%%:*}; R=${ROW#*:}; F=${R%%:*}; SP=${R#*:}
  if run_one "m0_${F}.saif" "mode0_${T}" "$SP"; then
    C=$(parse_cov "rb_mode0_${T}.txt"); P=$(parse_power "rb_mode0_${T}.txt")
  else C=0; P=null; fi
  N=$(parse_n "rb_mode0_${T}.log")
  echo "LAYOUT $T (file $F, strip $SP): matched ${C}% (${N} of 45325 nets)  baseline ${P} W"
  ship_log
  if awk "BEGIN{exit !($C > $BESTC)}"; then BEST=$T; BESTF=$F; BESTS=$SP; BESTC=$C; fi
done
echo "BEST LAYOUT: $BEST at ${BESTC}%"
if awk "BEGIN{exit !($BESTC < 20)}"; then
  echo "=== STEP 4b top folder did not fix it; running small name test ==="
  cat > dump.tcl <<EOF
open_checkpoint $USABLE_DCP
set f [open "$PWORK/nt_core_nets.txt" w]
foreach n [get_nets -hierarchical -regexp {WRAPPER/CL/CORE/[^/]*}] { puts \$f \$n }
close \$f
set f [open "$PWORK/nt_box_nets.txt" w]
foreach n [get_nets -hierarchical -regexp {.*boxes\[0\]\.box_i/.*}] { puts \$f \$n }
close \$f
quit
EOF
  vivado -mode batch -source dump.tcl > dump.log 2>&1
  python3 gen_name_test.py nt_core_nets.txt nt_box_nets.txt tests || echo "could not build test files"
  if [ -f tests/tests.txt ]; then
    {
      echo "open_checkpoint $USABLE_DCP"
      while read -r FORM SP; do
        echo "catch {reset_switching_activity -all}"
        echo "puts \"TEST_BEGIN $FORM\""
        if [ "$SP" = "-" ]; then
          echo "if {[catch {read_saif $PWORK/tests/T_$FORM.saif} e]} { puts \"TEST_ERR $FORM \$e\" }"
        else
          echo "if {[catch {read_saif -strip_path $SP $PWORK/tests/T_$FORM.saif} e]} { puts \"TEST_ERR $FORM \$e\" }"
        fi
        echo "puts \"TEST_END $FORM\""
      done < tests/tests.txt
      echo "quit"
    } > test.tcl
    vivado -mode batch -source test.tcl > test12.log 2>&1
    aws s3 cp test12.log "s3://$BUCKET/step3/results/test12.log" 2>/dev/null || true
    aws s3 cp tests/ "s3://$BUCKET/step3/results/name_tests12/" --recursive 2>/dev/null || true
    echo "=== NAME TEST RESULTS ==="
    grep -E "TEST_BEGIN|TEST_ERR|Design nets matched|^ERROR" test12.log
  fi
  fail "best layout only matched ${BESTC}% (need 20%+). Layout numbers above. NOT writing results."
fi
echo "STEP 4 DONE"

# ---- Step 5: all 3 modes with the best variant ----
echo "=== STEP 5 per-mode heat with $BEST ==="
declare -a ENT
i=0
for MODE_NAME in baseline checkerboard guard; do
  if [ $i -ne 0 ]; then run_one "m${i}_${BESTF}.saif" "mode${i}_${BEST}" "$BESTS" || fail "mode $i Vivado error"; fi
  P=$(parse_power "rb_mode${i}_${BEST}.txt"); C=$(parse_cov "rb_mode${i}_${BEST}.txt")
  DYN=$(grep -i "| Dynamic (W)" "rb_mode${i}_${BEST}.txt" | head -1 | grep -oE '[0-9]+(\.[0-9]+)?' | head -1)
  echo "HEAT mode $i ($MODE_NAME): total ${P} W, dynamic ${DYN:-null} W, nets matched ${C}%"
  ENT+=("    {\"mode\": $i, \"name\": \"$MODE_NAME\", \"total_watts\": $P, \"dynamic_watts\": ${DYN:-null}, \"nets_matched_pct\": $C}")
  i=$((i+1)); ship_log
done
{
  echo "{"
  echo "  \"build\": \"unlocked rebuild 2026-11-28 (DCP 2026_11_28-014001), 1024 boxes, 250 MHz\","
  echo "  \"saif_layout\": \"$BEST\","
  echo "  \"per_mode\": ["
  n=${#ENT[@]}; for ((j=0;j<n;j++)); do if [ $j -lt $((n-1)) ]; then printf '%s,\n' "${ENT[$j]}"; else printf '%s\n' "${ENT[$j]}"; fi; done
  echo "  ],"
  echo "  \"note\": \"Vivado report_power estimates on the routed F2 design using each mode's recorded switching activity. Not a physical meter reading. Watts = heat produced.\""
  echo "}"
} > power_results.json
cat power_results.json
aws s3 cp power_results.json "s3://$BUCKET/step3/results/power_results.json" || echo "results upload failed"
echo "=== SAIF FIX12 DONE $(date -u) ==="
kill $TIMER_PID 2>/dev/null || true
ship_log
/sbin/shutdown -h now
