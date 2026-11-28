# Bard Guard step 4 -- BIG TEST (ran 2026-11-28 on a real F2 card -- results in results/ and ../RESULTS.md Test 4)

One f2.6xlarge run: build 32,768-box and 16,384-box designs side by side,
make AFIs, load the best one, run the full test sequence with the card's
power meter + 4 on-chip surge readers. Results -> s3://YOUR-S3-BUCKET/step4/results/

## Upload (local file -> S3 key), bucket YOUR-S3-BUCKET

| local (~/workspace/bard-guard/step4_big/) | S3 key |
|---|---|
| rtl/cl_bard_guard.sv | step4/rtl/cl_bard_guard.sv |
| rtl/bg_regs.v | step4/rtl/bg_regs.v |
| rtl/bg_core.v | step4/rtl/bg_core.v |
| rtl/bg_group.v | step4/rtl/bg_group.v |
| rtl/bg_cluster.v | step4/rtl/bg_cluster.v |
| rtl/bg_box.v | step4/rtl/bg_box.v |
| rtl/bg_sumtree.v | step4/rtl/bg_sumtree.v |
| rtl/bg_tdc.v | step4/rtl/bg_tdc.v |
| rtl/cl_bard_guard_defines.vh | step4/rtl/cl_bard_guard_defines.vh |
| rtl/cl_id_bard_guard.vh | step4/rtl/cl_id_bard_guard.vh |
| constraints/cl_synth_user.xdc | step4/constraints/cl_synth_user.xdc |
| constraints/cl_timing_user.xdc | step4/constraints/cl_timing_user.xdc |
| constraints/small_shell_cl_pnr_user.xdc | step4/constraints/small_shell_cl_pnr_user.xdc |
| code/run_big.sh | step4/code/run_big.sh |
| code/run_tests.sh | step4/code/run_tests.sh |
| code/bg_tool.c | step4/code/bg_tool.c |
| code/summarize.py | step4/code/summarize.py |
| code/patch_encrypt.py | step4/code/patch_encrypt.py |

Shortcut (same thing, from a machine with the AWS CLI):

    cd ~/workspace/bard-guard/step4_big
    aws s3 sync rtl/ s3://YOUR-S3-BUCKET/step4/rtl/ --exclude "*" --include "*.v" --include "*.sv" --include "*.vh"
    aws s3 sync constraints/ s3://YOUR-S3-BUCKET/step4/constraints/
    aws s3 sync code/ s3://YOUR-S3-BUCKET/step4/code/ --exclude "*" --include run_big.sh --include run_tests.sh --include bg_tool.c --include summarize.py --include patch_encrypt.py

`sim/` is local testing only -- do not upload.

## Instance

f2.6xlarge, ami-069f868732bb588dc, YOUR-SUBNET (us-east-1a),
IAM instance profile HiveOS-Builder-S3, 200 GiB gp3 root, no key pair,
shutdown behavior Terminate, user-data = code/user_data.sh.

## Local checks

    cd ~/workspace/bard-guard/step4_big
    iverilog -g2012 -o /tmp/tbc.vvp sim/tb_core.v rtl/bg_core.v rtl/bg_group.v rtl/bg_cluster.v rtl/bg_box.v rtl/bg_sumtree.v && vvp -n /tmp/tbc.vvp
    iverilog -g2012 -o /tmp/tbcl.vvp sim/tb_cl.v sim/sim_cl.v sim/unisim_sim.v rtl/bg_regs.v rtl/bg_tdc.v rtl/bg_core.v rtl/bg_group.v rtl/bg_cluster.v rtl/bg_box.v rtl/bg_sumtree.v && vvp -n /tmp/tbcl.vvp
    iverilog -g2012 -o /tmp/tbc4k.vvp sim/tb_core4k.v rtl/bg_core.v rtl/bg_group.v rtl/bg_cluster.v rtl/bg_box.v rtl/bg_sumtree.v && vvp -n /tmp/tbc4k.vvp
    # host side against a fake card (sim/mock_fpga.c) + fake meter script:
    gcc -std=gnu11 -Wall -Werror -I<aws-fpga>/sdk/userspace/include -o /tmp/bg_tool_mock code/bg_tool.c sim/mock_fpga.c
    MAIN_SECS=2 OFF_SECS=2 SWEEP_SECS=1 SLOT=1 bash code/run_tests.sh /tmp/bg_tool_mock /tmp/mockres && python3 code/summarize.py /tmp/mockres

Results of these checks (2026-11-28 ~07:30 MST): TB_CORE PASS, TB_CL PASS,
TB_CORE4K PASS, mock run 47 windows / 0 check failures, bash -n clean,
gcc -fsyntax-only -Wall -Werror clean against the real aws-fpga f2 SDK headers.
