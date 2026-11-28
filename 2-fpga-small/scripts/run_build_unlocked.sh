#!/bin/bash
# ============================================================================
# Bard Guard -- F2 build + AFI + hardware test + power, all on the F2 instance.
# Hive Pulse Interactive, Step 3 FPGA design, 2026-11-20.
#
# Runs as root from user-data on an f2.6xlarge with the FPGA Developer AMI
# (1.19.2, Ubuntu 24.04, Vivado 2025.2). IAM role HiveOS-Builder-S3.
#
# Phases:
#   0  prove S3 access up front (sts + ls) -- fail loud if broken
#   1  sync RTL + code from S3, clone the HDK (branch f2), hdk_setup.sh,
#      sdk_setup.sh (builds/installs the AFI management tools)
#   2  create the CL from CL_TEMPLATE, drop our RTL in
#   3  build the DCP with aws_build_dcp_from_cl.py (~30 min on F2)
#   4  tarball to S3, create-fpga-image, poll until the AFI is available
#   5  load the AFI, compile + run test_bard_guard.c (3 modes, 10 s each),
#      save the hardware counters to S3
#   6  power (run_power.sh): Route A vectorless report_power on the
#      implemented design; Route B SAIF per mode + report_power per SAIF.
#      If phase 6 fails, the run still ends cleanly -- phase 5's results
#      are already in S3.
# Then the instance shuts itself down (shutdown behavior = Terminate).
#
# The log is shipped to s3://$BUCKET/step3/run_build_unlocked.log on EVERY exit
# (trap) and every 5 minutes during the build, so a failure always leaves
# a log showing where it failed. Nothing is spent on a second instance:
# the same f2.6xlarge builds AND tests (it has the one FPGA).
# ============================================================================
set -u
# Vivado needs HOME (it expands "~" for its own files). Cloud-init user-data
# runs with a sparse environment where HOME may be unset -- that is what
# killed the 09:32 attempt at STEP 3 ("couldn't find HOME environment
# variable to expand path"). Set it up front so every step has it.
export HOME="${HOME:-/root}"
BUCKET=YOUR-S3-BUCKET
WORK=/root/bard_guard
LOG=/root/run_build_unlocked.log
exec > "$LOG" 2>&1

ship_log() { aws s3 cp "$LOG" "s3://$BUCKET/step3/run_build_unlocked.log" 2>/dev/null || true; }
trap ship_log EXIT

fail() { echo "BUILD UNLOCKED FAILED: $1"; ship_log; /sbin/shutdown -h now; exit 1; }

# Hard shutdown timer: 5 hours, in case anything hangs.
(sleep 18000; /sbin/shutdown -h now) &
TIMER_PID=$!

echo "=== BUILD UNLOCKED start $(date -u) ==="

# ---- Step 0: prove S3 access ----
echo "STEP 0 sts + bucket ls"
aws sts get-caller-identity || fail "sts failed"
aws s3 ls "s3://$BUCKET/step3/" || fail "bucket ls failed"
echo "STEP 0 DONE"

# ---- Step 1: code + HDK + SDK ----
echo "STEP 1 sync RTL and code"
mkdir -p "$WORK/rtl" "$WORK/code"
aws s3 sync "s3://$BUCKET/step3/rtl/" "$WORK/rtl/" || fail "rtl sync failed"
aws s3 sync "s3://$BUCKET/step3/code/" "$WORK/code/" || fail "code sync failed"
ls -la "$WORK/rtl" "$WORK/code"

echo "STEP 1 clone HDK branch f2"
which git || (apt-get update -qq && apt-get install -y -qq git) || fail "git install failed"
if [ ! -d "$WORK/aws-fpga" ]; then
    git clone --depth 1 --branch f2 https://github.com/aws/aws-fpga.git "$WORK/aws-fpga" || fail "HDK clone failed"
fi
cd "$WORK/aws-fpga" || fail "cd aws-fpga failed"
# Vivado ships with the FPGA Developer AMI but is NOT on PATH until its
# settings are sourced -- hdk_setup.sh quits with "Please install/enable
# Vivado" without it (that is what killed the first build at 08:28).
# Source the first settings64.sh found, then prove vivado is reachable.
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
    # The Vivado/Vitis settings scripts reference variables (e.g. PYTHONPATH)
    # that may be unset; this driver runs with set -u, which would kill it
    # on the first unset reference (that is what killed the 09:15 retry).
    # Disable nounset just for the source, then turn it back on.
    set +u
    # shellcheck disable=SC1090
    source "$VIVADO_SETTINGS"
    set -u
fi
which vivado || fail "vivado not found on PATH even after sourcing settings64.sh"
# shellcheck disable=SC1091
source hdk_setup.sh || fail "hdk_setup.sh failed"
echo "HDK_DIR=$HDK_DIR"
# shellcheck disable=SC1091
source sdk_setup.sh || fail "sdk_setup.sh failed"
which fpga-load-local-image || fail "fpga-load-local-image not on PATH after sdk_setup"
echo "STEP 1 DONE"

# ---- Step 2: create the CL, drop our RTL in ----
echo "STEP 2 create CL cl_bard_guard"
CL_DIR="$WORK/aws-fpga/hdk/cl/examples/cl_bard_guard"
python3 hdk/cl/examples/create_new_cl.py --new_cl_name cl_bard_guard || fail "create_new_cl failed"
cp "$WORK/rtl/cl_bard_guard.sv"             "$CL_DIR/design/cl_bard_guard.sv" || fail "copy cl_bard_guard.sv"
cp "$WORK/rtl/bard_guard_box.v"            "$CL_DIR/design/" || fail "copy box"
cp "$WORK/rtl/bard_guard_top.v"            "$CL_DIR/design/" || fail "copy top"
cp "$WORK/rtl/bard_guard_regs.v"           "$CL_DIR/design/" || fail "copy regs"
cp "$WORK/rtl/cl_bard_guard_defines.vh"    "$CL_DIR/design/" || fail "copy defines"
cp "$WORK/rtl/cl_id_bard_guard.vh"         "$CL_DIR/design/" || fail "copy id defines"
# The build script (aws_build_dcp_from_cl.py) reads the PCIe IDs from
# CL_DIR/design/cl_id_defines.vh to build the AFI manifest -- it does NOT
# know about our cl_id_bard_guard.vh name. Deleting the template's file
# (what the 11:44 attempt did) makes the build die AFTER Vivado finishes
# the DCP ("Cannot find cl_id_defines.vh"). So overwrite it with OUR IDs
# instead of deleting it; the .sv still includes cl_id_bard_guard.vh.
cp "$WORK/rtl/cl_id_bard_guard.vh" "$CL_DIR/design/cl_id_defines.vh" || fail "copy id defines as cl_id_defines.vh"
ls -la "$CL_DIR/design/"
echo "STEP 2 DONE"
ship_log

echo "STEP 2b turn off source encryption (Bard Guard is open)"
ENC_FILES=$(grep -Rl --include="*.tcl" -E "^[[:space:]]*encrypt[[:space:]]" "$CL_DIR/build/scripts/" "$HDK_DIR/common/shell_stable/build/scripts/" 2>/dev/null | xargs -r -n1 readlink -f | sort -u)
echo "encrypt TCL files found: $ENC_FILES"
[ -n "$ENC_FILES" ] || fail "no TCL file with an encrypt command found -- cannot unlock"
for f in $ENC_FILES; do python3 "$WORK/code/patch_encrypt.py" "$f" || fail "patch_encrypt failed on $f"; grep -n "BARDGUARD-UNLOCKED" "$f"; done
echo "STEP 2b DONE"
ship_log

# ---- Step 3: build the DCP ----
echo "STEP 3 build DCP (this is the long step, ~30 min on F2)"
export CL_DIR
# The build script runs `vivado -source build_all.tcl` with a RELATIVE path,
# and build_all.tcl lives in $CL_DIR/build/scripts/ (a symlink to the shared
# one in hdk/common/shell_stable/build/scripts/). Running from $CL_DIR/build/
# is one level too high -- that is what killed the 10:10 attempt at STEP 3
# ("couldn't read file build_all.tcl"). Fail loud if it is not where it
# should be, instead of letting Vivado die cryptically.
BUILD_SCRIPTS_DIR="$CL_DIR/build/scripts"
[ -f "$BUILD_SCRIPTS_DIR/build_all.tcl" ] || fail "build_all.tcl not found in $BUILD_SCRIPTS_DIR -- $CL_DIR/build contains: $(ls "$CL_DIR/build" 2>&1)"
cd "$BUILD_SCRIPTS_DIR" || fail "cd CL build/scripts failed"
ls -la build_all.tcl
BUILD_SCRIPT="$HDK_DIR/common/shell_stable/build/scripts/aws_build_dcp_from_cl.py"
python3 "$BUILD_SCRIPT" --help 2>&1 | head -30 || true
(while true; do sleep 300; ship_log; done) &
SYNC_PID=$!
python3 "$BUILD_SCRIPT" -c cl_bard_guard 2>&1 | tee "$WORK/build_dcp.log"
BUILD_RC=${PIPESTATUS[0]}
kill $SYNC_PID 2>/dev/null || true
aws s3 cp "$WORK/build_dcp.log" "s3://$BUCKET/step3/build_dcp_unlocked.log" || true
[ "$BUILD_RC" -eq 0 ] || fail "DCP build failed (rc=$BUILD_RC) -- see build_dcp.log"
echo "STEP 3 DONE"
ship_log


# ---- Step 3b: prove the build used PLAIN sources ----
echo "STEP 3b check post-encryption sources are plain text"
ENC_DIR=$(find "$CL_DIR/build" -type d -name "*post_enc*" | head -1)
echo "post-enc dir: $ENC_DIR"; ls -la "$ENC_DIR" || true
[ -n "$ENC_DIR" ] || fail "post-encryption source dir not found"
if grep -l "pragma protect" "$ENC_DIR"/*bard_guard* 2>/dev/null; then fail "Bard Guard sources are STILL encrypted after the patch"; fi
grep -l "module bard_guard_top" "$ENC_DIR"/* || fail "bard_guard_top not found in plain text in $ENC_DIR"
echo "STEP 3b DONE: Bard Guard sources built in plain text"
ship_log

# ---- Step 4: tarball -> S3 (separate key; the AFI tarball is left alone) ----
echo "STEP 4 upload unlocked DCP tarball"
TARBALL=$(find "$CL_DIR/build" -name "*.tar" -path "*to_aws*" | head -1)
[ -n "$TARBALL" ] || TARBALL=$(find "$CL_DIR/build" -name "*.tar" | head -1)
[ -n "$TARBALL" ] || fail "no DCP tarball found under $CL_DIR/build"
echo "tarball: $TARBALL"; ls -la "$TARBALL"
aws s3 cp "$TARBALL" "s3://$BUCKET/step3/afi_unlocked/bard-guard.tar" || fail "tarball upload failed"
echo "STEP 4 DONE"
echo "=== BUILD UNLOCKED DONE $(date -u) -- handing off to the heat test ==="
ship_log

# ---- Step 5: run the whole-design heat test on the unlocked build ----
aws s3 cp "s3://$BUCKET/step3/code/run_saif_fix10.sh" /root/run_saif_fix10.sh || fail "fix10 download failed"
kill $TIMER_PID 2>/dev/null || true
trap - EXIT
ship_log
export TAR_KEY=step3/afi_unlocked/bard-guard.tar
exec bash /root/run_saif_fix10.sh
