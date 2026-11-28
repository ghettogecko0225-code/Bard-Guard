#!/bin/bash
# ============================================================================
# Bard Guard step 4 -- BIG TEST driver: build + AFI + hardware test, all on
# one f2.6xlarge. Hive Pulse Interactive, 2026-11-28.
# Pattern: step3/run_build_unlocked.sh + run_build_f2.sh (proven), plus the
# disposable_cloud_runs skill (S3 check first, log shipped every 5 min and on
# every exit, heartbeat, hard self-terminate timer, fail loud).
#
# Runs as root from user-data (FPGA Developer AMI, Vivado on board), IAM role
# HiveOS-Builder-S3, instance shutdown behavior = Terminate.
#
#   0  prove S3 access + identity; create the step4/ folders
#   1  sync step4/rtl, step4/code, step4/constraints; HDK (branch f2),
#      Vivado, hdk_setup.sh, sdk_setup.sh
#   2  two CLs side by side: cl_bard_guard (32,768 boxes) and cl_bg16k
#      (16,384 boxes, the fallback); unlocked (no source encryption)
#   3  build both DCPs IN PARALLEL. As each finishes: timing check, reports
#      to S3, tarball to S3, create-fpga-image.
#        - 16k: AFI requested as soon as it builds
#        - 32k: AFI requested only if it builds AND meets timing
#        - 32k build still running 3.5 h after start -> stopped, use 16k
#   4  wait for the AFIs; use 32k if its AFI is available, else 16k
#   5  load the AFI, compile bg_tool, run run_tests.sh (~85 min), results
#      synced to S3 every 5 min and at the end, summarize.py -> JSON + CSV
# Then the instance shuts down (= terminates). Hard timer: 7 hours.
# Log: s3://$BUCKET/step4/run_big.log  Results: s3://$BUCKET/step4/results/
# ============================================================================
set -u
export HOME="${HOME:-/root}"
BUCKET=YOUR-S3-BUCKET
P=step4
WORK=/root/bg4
LOG=/root/run_big.log
RES=$WORK/results
T0=$(date +%s)
BUILD_DEADLINE=$((T0 + 12600))     # 3.5 h: stop waiting for the 32k build
mkdir -p "$WORK" "$RES"
exec > "$LOG" 2>&1

ship_log() { aws s3 cp "$LOG" "s3://$BUCKET/$P/run_big.log" --only-show-errors 2>/dev/null || true; }
ship_results() { aws s3 sync "$RES/" "s3://$BUCKET/$P/results/" --only-show-errors 2>/dev/null || true; }
on_exit() { echo "=== EXIT $(date -u) (elapsed $(( ($(date +%s) - T0) / 60 )) min) ==="; ship_results; ship_log; }
trap on_exit EXIT
fail() { echo "BIG TEST FAILED: $1"; on_exit; trap - EXIT; /sbin/shutdown -h now; exit 1; }
ts() { date -u +%H:%M:%S; }

# Hard self-terminate timer: 7 hours, whatever happens.
(sleep 25200; echo "HARD TIMER (7 h) -- shutting down"; aws s3 cp "$LOG" "s3://$BUCKET/$P/run_big.log" 2>/dev/null; /sbin/shutdown -h now) &
# Log shipper + heartbeat every 5 minutes for the whole run.
(while true; do sleep 300; echo "[heartbeat $(ts)] alive, elapsed $(( ($(date +%s) - T0) / 60 )) min"; ship_log; done) &
SHIP_PID=$!

echo "=== BIG TEST start $(date -u) ==="
uname -a; nproc; free -g; df -h /

# ---- Step 0: S3 + identity ----
echo "STEP 0 identity + bucket"
aws sts get-caller-identity || fail "sts failed (no instance role?)"
aws s3 ls "s3://$BUCKET/$P/" || fail "bucket ls failed"
for d in rtl code constraints afi afi/logs logs results; do
    aws s3api put-object --bucket "$BUCKET" --key "$P/$d/" >/dev/null || fail "cannot create s3 folder $P/$d/"
done
echo "STEP 0 DONE"; ship_log

# ---- Step 1: sources + HDK + SDK ----
echo "STEP 1 sync sources"
mkdir -p "$WORK/rtl" "$WORK/code" "$WORK/constraints"
aws s3 sync "s3://$BUCKET/$P/rtl/" "$WORK/rtl/" || fail "rtl sync failed"
aws s3 sync "s3://$BUCKET/$P/code/" "$WORK/code/" || fail "code sync failed"
aws s3 sync "s3://$BUCKET/$P/constraints/" "$WORK/constraints/" || fail "constraints sync failed"
ls -la "$WORK/rtl" "$WORK/code" "$WORK/constraints"
RTL_FILES="cl_bard_guard.sv bg_regs.v bg_core.v bg_group.v bg_cluster.v bg_box.v bg_sumtree.v bg_tdc.v cl_bard_guard_defines.vh cl_id_bard_guard.vh"
for f in $RTL_FILES; do [ -f "$WORK/rtl/$f" ] || fail "missing rtl/$f"; done
for f in bg_tool.c run_tests.sh summarize.py patch_encrypt.py; do [ -f "$WORK/code/$f" ] || fail "missing code/$f"; done
for f in cl_synth_user.xdc cl_timing_user.xdc small_shell_cl_pnr_user.xdc; do [ -f "$WORK/constraints/$f" ] || fail "missing constraints/$f"; done

echo "STEP 1 clone HDK branch f2"
which git || (apt-get update -qq && apt-get install -y -qq git) || fail "git install failed"
[ -d "$WORK/aws-fpga" ] || git clone --depth 1 --branch f2 https://github.com/aws/aws-fpga.git "$WORK/aws-fpga" || fail "HDK clone failed"
cd "$WORK/aws-fpga" || fail "cd aws-fpga failed"
VIVADO_SETTINGS=""
for cand in /opt/Xilinx/Vivado/*/settings64.sh /tools/Xilinx/Vivado/*/settings64.sh; do
    [ -f "$cand" ] && { VIVADO_SETTINGS="$cand"; break; }
done
[ -n "$VIVADO_SETTINGS" ] || VIVADO_SETTINGS=$(find /opt /tools /usr/local -maxdepth 5 -name settings64.sh -path "*Vivado*" 2>/dev/null | head -1)
if [ -n "$VIVADO_SETTINGS" ]; then
    echo "sourcing $VIVADO_SETTINGS"
    set +u
    # shellcheck disable=SC1090
    source "$VIVADO_SETTINGS"
    set -u
fi
which vivado || fail "vivado not on PATH"
set +u
# shellcheck disable=SC1091
source hdk_setup.sh || fail "hdk_setup.sh failed"
# shellcheck disable=SC1091
source sdk_setup.sh || fail "sdk_setup.sh failed"
set -u
echo "HDK_DIR=$HDK_DIR SDK_DIR=$SDK_DIR"
which fpga-load-local-image || fail "fpga-load-local-image not on PATH after sdk_setup"
echo "STEP 1 DONE"; ship_log

# ---- Step 2: two CLs ----
# make_cl <cl name> <nboxes>
make_cl() {
    local name=$1 nb=$2
    local d="$WORK/aws-fpga/hdk/cl/examples/$name"
    python3 "$WORK/aws-fpga/hdk/cl/examples/create_new_cl.py" --new_cl_name "$name" || return 1
    for f in $RTL_FILES; do cp "$WORK/rtl/$f" "$d/design/" || return 1; done
    if [ "$name" != "cl_bard_guard" ]; then
        rm -f "$d/design/cl_bard_guard.sv"
        sed -e "s/^module cl_bard_guard\b/module $name/" \
            -e "s/parameter NBOXES = 32768/parameter NBOXES = $nb/" \
            -e "s/endmodule \/\/ cl_bard_guard/endmodule \/\/ $name/" \
            "$WORK/rtl/cl_bard_guard.sv" > "$d/design/$name.sv" || return 1
        grep -q "^module $name" "$d/design/$name.sv" || return 1
        grep -q "parameter NBOXES = $nb" "$d/design/$name.sv" || return 1
    fi
    cp "$WORK/rtl/cl_id_bard_guard.vh" "$d/design/cl_id_defines.vh" || return 1
    for f in cl_synth_user.xdc cl_timing_user.xdc small_shell_cl_pnr_user.xdc; do
        cp "$WORK/constraints/$f" "$d/build/constraints/$f" || return 1
    done
    echo "--- $name design/ and constraints/:"; ls -la "$d/design/" "$d/build/constraints/"
    grep -n "^module\|parameter NBOXES" "$d/design/$name.sv"
}
echo "STEP 2 create CLs"
cd "$WORK/aws-fpga" || fail "cd aws-fpga"
make_cl cl_bard_guard 32768 || fail "make_cl 32k failed"
make_cl cl_bg16k 16384 || fail "make_cl 16k failed"
CL32="$WORK/aws-fpga/hdk/cl/examples/cl_bard_guard"
CL16="$WORK/aws-fpga/hdk/cl/examples/cl_bg16k"

echo "STEP 2b unlocked build (Bard Guard is open): turn off source encryption"
ENC_FILES=$(grep -Rl --include="*.tcl" -E "^[[:space:]]*encrypt[[:space:]]" "$CL32/build/scripts/" "$CL16/build/scripts/" "$HDK_DIR/common/shell_stable/build/scripts/" 2>/dev/null | xargs -r -n1 readlink -f | sort -u)
echo "encrypt TCL files: $ENC_FILES"
[ -n "$ENC_FILES" ] || fail "no TCL file with an encrypt command found"
for f in $ENC_FILES; do
    grep -q "BARDGUARD-UNLOCKED" "$f" || python3 "$WORK/code/patch_encrypt.py" "$f" || fail "patch_encrypt failed on $f"
    grep -n "BARDGUARD-UNLOCKED" "$f"
done
BUILD_SCRIPT="$HDK_DIR/common/shell_stable/build/scripts/aws_build_dcp_from_cl.py"
NOENC=""
python3 "$BUILD_SCRIPT" --help 2>&1 | grep -q -- "--no-encrypt" && NOENC="--no-encrypt"
echo "build flag: ${NOENC:-(none)}"
echo "STEP 2 DONE"; ship_log

# ---- Step 3: parallel builds ----
# start_build <cl name> <cl dir> -> echoes pid
start_build() {
    local name=$1 d=$2
    [ -f "$d/build/scripts/build_all.tcl" ] || { echo "no build_all.tcl in $d/build/scripts"; return 1; }
    ( export CL_DIR="$d"; cd "$d/build/scripts" && \
      python3 "$BUILD_SCRIPT" -c "$name" -t "$name" $NOENC > "$WORK/build_$name.log" 2>&1; \
      echo $? > "$WORK/build_$name.rc" ) > /dev/null 2>&1 &
    echo $!
}
echo "STEP 3 start both builds $(ts)"
rm -f "$WORK"/build_*.rc
PID32=$(start_build cl_bard_guard "$CL32") || fail "start 32k build"
PID16=$(start_build cl_bg16k "$CL16") || fail "start 16k build"
echo "32k build pid $PID32, 16k build pid $PID16"

# finish_build <cl name> <cl dir> <short> -> sets BUILD_OK_<short>, TIMING_<short>; uploads tar
AFI_32=""; AFI_16=""; AGFI_32=""; AGFI_16=""; TIMING_32="?"; TIMING_16="?"; STATE_32="none"; STATE_16="none"
finish_build() {
    local name=$1 d=$2 s=$3 rc
    rc=$(cat "$WORK/build_$name.rc" 2>/dev/null || echo 99)
    echo "build $name finished rc=$rc at $(ts)"
    aws s3 cp "$WORK/build_$name.log" "s3://$BUCKET/$P/logs/build_$name.log" --only-show-errors || true
    aws s3 sync "$d/build/reports/" "s3://$BUCKET/$P/logs/reports_$name/" --only-show-errors || true
    for f in "$d"/build/scripts/*.vivado.log "$d"/build/scripts/*.log; do
        [ -f "$f" ] && aws s3 cp "$f" "s3://$BUCKET/$P/logs/$name/$(basename "$f")" --only-show-errors
    done
    tail -40 "$WORK/build_$name.log"
    [ "$rc" = "0" ] || { echo "build $name FAILED (rc=$rc)"; return 1; }
    if [ -n "$(find "$d/build/checkpoints" -name "*VIOLATED*" 2>/dev/null | head -1)" ]; then
        eval "TIMING_$s=VIOLATED"; echo "build $name: TIMING NOT MET (VIOLATED checkpoint present)"
    else
        eval "TIMING_$s=met"; echo "build $name: timing met"
    fi
    grep -A3 -i "Design Timing Summary\|WNS(ns)" "$d"/build/reports/*timing_summary* 2>/dev/null | head -12 || true
    grep -i -m5 "CLB LUTs\|CLB Registers\|CARRY8" "$d"/build/reports/*utilization* 2>/dev/null || true
    # plain-source check (unlocked build)
    local enc
    enc=$(find "$d/build" -type d -name "*post_enc*" | head -1)
    if [ -n "$enc" ] && grep -l "pragma protect" "$enc"/bg_* 2>/dev/null; then echo "WARNING: sources still encrypted in $enc"; fi
    local tarball
    tarball=$(find "$d/build" -name "*.tar" -path "*to_aws*" | head -1)
    [ -n "$tarball" ] || tarball=$(find "$d/build" -name "*.tar" | head -1)
    [ -n "$tarball" ] || { echo "no tarball for $name"; return 1; }
    ls -la "$tarball"
    aws s3 cp "$tarball" "s3://$BUCKET/$P/afi/bard-guard-$s.tar" --only-show-errors || { echo "tar upload failed"; return 1; }
    return 0
}
# request_afi <short> <nboxes>
request_afi() {
    local s=$1 nb=$2 j
    j=$(aws ec2 create-fpga-image --name "bard-guard-step4-$s-$(date +%Y%m%d-%H%M)" \
        --description "Bard Guard step 4 big test, $nb boxes + 4 surge readers" \
        --input-storage-location Bucket=$BUCKET,Key=$P/afi/bard-guard-$s.tar \
        --logs-storage-location Bucket=$BUCKET,Key=$P/afi/logs/$s/ \
        --region us-east-1) || { echo "create-fpga-image $s failed"; return 1; }
    echo "$j" > "$WORK/afi_$s.json"
    aws s3 cp "$WORK/afi_$s.json" "s3://$BUCKET/$P/afi/afi_$s.json" --only-show-errors || true
    eval "AFI_$s=$(echo "$j" | python3 -c "import json,sys;print(json.load(sys.stdin)['FpgaImageId'])")"
    eval "AGFI_$s=$(echo "$j" | python3 -c "import json,sys;print(json.load(sys.stdin)['FpgaImageGlobalId'])")"
    eval "STATE_$s=pending"
    echo "AFI $s requested: $(eval echo \$AFI_$s) / $(eval echo \$AGFI_$s)"
}
afi_state() {   # <afi id>
    aws ec2 describe-fpga-images --fpga-image-ids "$1" --region us-east-1 \
        --query 'FpgaImages[0].State.Code' --output text 2>/dev/null || echo "unknown"
}

kill_build_32() {   # stop every process working inside the 32k CL folder
    local p
    for p in $(pgrep -f "aws_build_dcp_from_cl.py -c cl_bard_guard") $(pgrep -f vivado); do
        readlink "/proc/$p/cwd" 2>/dev/null | grep -q "/cl_bard_guard/" && kill "$p" 2>/dev/null
    done
    kill "$PID32" 2>/dev/null || true
}
DONE32=0; DONE16=0
while true; do
    now=$(date +%s)
    if [ $DONE16 -eq 0 ] && ! kill -0 "$PID16" 2>/dev/null; then
        DONE16=1
        if finish_build cl_bg16k "$CL16" 16; then request_afi 16 16384 || STATE_16=failed; else STATE_16=failed; fi
        ship_log
    fi
    if [ $DONE32 -eq 0 ] && ! kill -0 "$PID32" 2>/dev/null; then
        DONE32=1
        if finish_build cl_bard_guard "$CL32" 32; then
            if [ "$TIMING_32" = "met" ]; then request_afi 32 32768 || STATE_32=failed
            else echo "32k missed timing -> not used"; STATE_32=failed; fi
        else STATE_32=failed; fi
        ship_log
    fi
    if [ $DONE32 -eq 0 ] && [ "$now" -ge "$BUILD_DEADLINE" ]; then
        echo "32k build still running at 3.5 h -> stopping it, using 16k"
        kill_build_32
        DONE32=1; STATE_32=failed
        aws s3 cp "$WORK/build_cl_bard_guard.log" "s3://$BUCKET/$P/logs/build_cl_bard_guard.log" --only-show-errors || true
    fi
    # AFI polling
    for s in 32 16; do
        st=$(eval echo \$STATE_$s)
        if [ "$st" = "pending" ]; then
            ns=$(afi_state "$(eval echo \$AFI_$s)")
            echo "[$(ts)] AFI $s state: $ns"
            [ "$ns" = "available" ] && eval "STATE_$s=available"
            [ "$ns" = "failed" ] && { eval "STATE_$s=failed"; aws s3 ls "s3://$BUCKET/$P/afi/logs/$s/" --recursive || true; }
        fi
    done
    # decide
    if [ "$STATE_32" = "available" ]; then CHOICE=32; break; fi
    if [ $DONE32 -eq 1 ] && [ "$STATE_32" = "failed" ]; then
        [ "$STATE_16" = "available" ] && { CHOICE=16; break; }
        [ $DONE16 -eq 1 ] && [ "$STATE_16" = "failed" ] && fail "neither the 32k nor the 16k design produced an AFI"
    fi
    # AFI wait limit: 70 min after a request with nothing else to wait for
    if [ $(( now - T0 )) -ge $(( 12600 + 4200 )) ]; then
        [ "$STATE_16" = "available" ] && { CHOICE=16; break; }
        fail "no AFI available 4h40m into the run (32k: $STATE_32, 16k: $STATE_16)"
    fi
    [ $DONE32 -eq 0 ] && [ -f "$WORK/build_cl_bard_guard.log" ] && echo "[$(ts)] 32k build: $(tail -1 "$WORK/build_cl_bard_guard.log" | cut -c1-150)"
    [ $DONE16 -eq 0 ] && [ -f "$WORK/build_cl_bg16k.log" ] && echo "[$(ts)] 16k build: $(tail -1 "$WORK/build_cl_bg16k.log" | cut -c1-150)"
    sleep 120
done
# Whatever is still building is no longer needed
[ $DONE32 -eq 0 ] && kill_build_32
pkill -f vivado 2>/dev/null || true
AGFI=$(eval echo \$AGFI_$CHOICE)
NB=$([ "$CHOICE" = "32" ] && echo 32768 || echo 16384)
echo "STEP 4 DONE: using the ${CHOICE}k design ($NB boxes), AGFI $AGFI, timing $(eval echo \$TIMING_$CHOICE)"
cat > "$RES/run_info.json" <<EOF
{"chosen_design": "${CHOICE}k", "nboxes": $NB, "agfi": "$AGFI",
 "timing_32k": "$TIMING_32", "afi_32k": "$STATE_32", "agfi_32k": "$AGFI_32",
 "timing_16k": "$TIMING_16", "afi_16k": "$STATE_16", "agfi_16k": "$AGFI_16",
 "clock": "clk_main_a0, recipe A1 (250 MHz)", "started_utc_epoch": $T0}
EOF
cat "$RES/run_info.json"
ship_results; ship_log

# ---- Step 5: load + test ----
echo "STEP 5 load AFI $AGFI on slot 0"
fpga-clear-local-image -S 0 || true
fpga-load-local-image -S 0 -I "$AGFI" || fail "fpga-load-local-image failed"
fpga-describe-local-image -S 0 -R -H | tee "$RES/afi_loaded.txt" || fail "describe failed"
grep -q "loaded" "$RES/afi_loaded.txt" || fail "AFI not shown as loaded"
cd "$WORK/code" || fail "cd code"
gcc -DCONFIG_LOGLEVEL=4 -std=gnu11 -g -O2 -Wall -Werror -I"$SDK_DIR/userspace/include" \
    -o bg_tool bg_tool.c -lfpga_mgmt || fail "bg_tool compile failed"
./bg_tool info || fail "bg_tool info failed (wrong AFI or register block not answering)"
(while true; do sleep 300; ship_results; done) &
RSYNC_PID=$!
bash "$WORK/code/run_tests.sh" "$WORK/code/bg_tool" "$RES"
TRC=$?
kill $RSYNC_PID 2>/dev/null || true
echo "run_tests.sh exit code $TRC (0 ok, 3 = finished with counter-check failures)"
python3 "$WORK/code/summarize.py" "$RES" || echo "summarize.py failed (raw readings.jsonl is still in S3)"
ship_results
[ "$TRC" -eq 0 ] || [ "$TRC" -eq 3 ] || fail "test sequence failed (exit $TRC) -- partial results are in s3://$BUCKET/$P/results/"
echo "STEP 5 DONE"
echo "=== BIG TEST DONE $(date -u) ==="
kill $SHIP_PID 2>/dev/null || true
on_exit
trap - EXIT
/sbin/shutdown -h now
