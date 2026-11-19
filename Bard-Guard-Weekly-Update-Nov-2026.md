# Bard Guard — Weekly Update

November 2026 • Hive Pulse Interactive • Kevin Neely, Caldwell, ID

*An update on our side of what we have done — from checking the saved files, to a full-scale simulation run, to the next step on FPGA hardware.*

## We moved from saved numbers to a real, repeatable run

This week we checked what was actually saved for Bard Guard, found that the early Step 1 and Step 2 files were not real simulations, and replaced them with a full, documented run at realistic scale. The checkerboard pattern held up across every size we tested, from 1,000 boxes to 1,000,000 boxes. The guard helped only when its power came from the recycled discharge net — on wall power, its overhead cost more than the small residual it corrected.

For the next step, measuring real watts on FPGA hardware, we confirmed that the original F1 plan is no longer available and that F2 is the replacement path in AWS. A quota increase needed for F2 has been submitted and explained to AWS. No FPGA design has been built yet, and no real-watt results exist yet. Everything in this update that is labeled as simulation units is a model result, not a hardware measurement.

## What Bard Guard is

Bard Guard is a tiled, double-sided, stacked checkerboard idea from Hive Pulse Interactive. Every Black / White pair — Black ON, White OFF — is boxed with its own tiny guard holding 180 degrees, intended to cancel heat at birth rather than remove it afterward. A discharge harvest net is intended to power the guards with recycled electromagnetic energy, so the guards do not add a separate wall-power load.

Kevin has stated clearly that Bard Guard is not patented. He wants it open, for the people, for everybody — effectively an open, free approach — and he is comfortable talking about it openly. The GitHub repository is github.com/GhettoGecko0225-code/Bard-Guard. At the time of this check it contained the theory paper (Impressive-Dreamer-Theory-Paper-V2.pdf) and no code.

- **Test idea:** Two switches per box in the test plan: a baseline with both switches operating normally, and a Bard Guard version in checkerboard with a guard.
- **Program:** AWS startup credits of $1,120 support the November 2026 AWS test plan.
- **Plan:** Three steps: (1) baseline simulation, (2) checkerboard plus guard simulation, (3) both versions on FPGA hardware for real watts.

## The saved Step 1 and Step 2 files were stubs, not simulations

We opened the files saved in Amazon S3 and checked them line by line. The main bucket is awsbardguard-709077774137-us-east-1-an, with folders for 01-baseline, 02-bard-guard-test, and 03-weekly update. Those folders in the main bucket were empty at the check on November 19, 2026. The actual early files were in the recovery bucket, bardguard-kevin-709077774137-recovery.

The Step 1 and Step 2 Python files in that recovery bucket were two-line stubs. They printed hardcoded saved results and contained no checkerboard, guard, switch, or measurement code. Both were marked as rebuilt from a saved result.

- Step 1 baseline: 0.04618 mW (hardcoded in the stub).
- Step 2 checkerboard plus guard: 0.04339 mW (hardcoded in the stub), described as a 6.04% drop.
- The arithmetic for that 6.04% figure checks out, but it was not produced by running a simulation in those files.

That finding is why we started over from Step 1 and ran a new simulation from scratch, with the model written down and the code saved.

## The big run: 1,000 to 1,000,000 boxes, run the same way at every size

The new run was completed on November 19, 2026, on the HiveOS instance (t3.xlarge, Ubuntu 26.04, NumPy 2.3.5). HiveOS was stopped after the run. The ladder covered 1,000, 10,000, 100,000, and 1,000,000 boxes, with 200 cycles and 10 repeats at each size. Total run time was 139.7 seconds.

The model follows the addendum specification. Each box is [A + B + Guard], with random thermal drift of Uniform(0, 0.5) radians per box. Without a guard, the sum drifts hot. The guard clamps drift to 0.05 radians. Guard overhead in the wall-powered case was modeled at 10% (0.20 units), reflecting the design goal that the guard must stay dumb and simple — roughly two transistors — because a complex guard was estimated at about 30% overhead instead of about 10%.

- Baseline: two switches operating normally, no checkerboard and no guard.
- Checkerboard, no guard: Black ON / White OFF only.
- Checkerboard plus guard, wall-powered: guard benefit minus its 10% overhead paid from wall power.
- Checkerboard plus guard, net-powered: guard powered by the discharge harvest net, so the overhead is not paid from wall power.

## At 1 million boxes, the checkerboard did most of the work

The table below reports normalized simulation units per box. These are not watts. Real watts can only come from the FPGA step. Means were flat across all sizes — 1,000, 10,000, 100,000, and 1,000,000 boxes gave essentially the same per-box results — so the pattern did not fall apart as scale increased.

| Configuration (1M boxes) | Units per box | Change vs. baseline |
| --- | --- | --- |
| Baseline — normal | 1.95885 | — |
| Checkerboard — no guard | 0.04115 | 97.90% lower |
| Checkerboard + guard — wall-powered | 0.20117 | 89.73% lower |
| Checkerboard + guard — net-powered | 0.00117 | 99.94% lower |

The important qualification is the guard result. On wall power, checkerboard plus guard (0.20117) was worse than checkerboard alone (0.04115), because the 0.20-unit overhead is larger than the tiny residual left after checkerboarding. The guard only wins in this model if the discharge net really powers it, or if guard overhead can be made much smaller than 10%. Proving that is a central job for the hardware step — the simulation alone does not prove it.

## Step 3 cannot use F1 — F2 is the replacement

We checked Step 3 in AWS in the us-east-1 region. The original plan called for an f1.2xlarge instance. That type is no longer available. F1 instances were retired on December 20, 2025, and only customers who ran F1 between December 2023 and December 2024 can launch them. Kevin did not run F1 in that window, so F1 cannot be launched for this project. That — not the quota alone — is why an F1 instance would not start even after an earlier quota approval.

The replacement family is F2, built on AMD Virtex UltraScale+ HBM VU47P FPGAs. The smallest F2 type, f2.6xlarge, is offered in us-east-1: 24 vCPUs, 256 GiB of memory, and 1 FPGA, at $1.98 per hour for Linux. The FPGA Developer AMI — Ubuntu 24.04, version 1.19.3 — is available in AWS Marketplace at $0 per hour for the software, on top of the instance cost.

## Quota is the current blocker for F2, and a request to 64 is now with AWS

There is no separate F2 quota. F2 uses the same family-level quota as F1: Running On-Demand F instances (quota code L-74FC7D96). That quota was approved at 8 vCPUs, which exactly covered one f1.2xlarge but does not cover one f2.6xlarge, which needs 24 vCPUs.

On November 19, 2026, we requested an increase from 8 to 64 vCPUs. Sixty-four was chosen deliberately: it is a standard request size, it covers build and test work in parallel (for example, two f2.6xlarge instances, or one larger F2 type), and even a partial approval of half — 32 vCPUs — would still be enough to run one f2.6xlarge. The applied value remains 8 until AWS approves a change.

- **Case:** Support case 179511613700619 — status at last check: Work in progress.
- **Note:** The Service Quotas form had no use-case field, so the original case was created with automatic text only.
- **Reply:** On November 19, 2026, at 12:27 MST, we posted a reply to the case with the full Bard Guard use case: Hive Pulse Interactive research, open and not patented, a two-switch checkerboard plus a tiny guard holding 180 degrees on FPGA, measuring real watts against a baseline in us-east-1, with the 1-million-box simulation already completed and saved to S3, using AWS startup credits.

AWS may approve, partially approve, or deny the request. No F2 instance has been launched, and no cost for F2 has been incurred, while the quota is still at 8.

## What is still missing, and what happens next

There is no FPGA code yet. The GitHub repository contains no Verilog or other hardware design, and no FPGA bitstream exists. Step 3 is therefore not just launching an instance. The two-switch baseline and the checkerboard-plus-guard version both have to be built as hardware designs, synthesized for F2, run on the FPGA, and measured for real watts with a defined measurement method. Until that is done, there are no real-watt results to report, and this update does not claim any.

1. **Quota:** Wait for the decision on case 179511613700619. If approved to at least 24 vCPUs, one f2.6xlarge can be launched.
2. **Design:** Build the baseline and Bard Guard FPGA designs before paying for F2 run time, so instance hours are spent measuring, not waiting on a first build.
3. **Measure:** Run both versions on F2 under the same conditions, record real watts, and save the raw data, method, and code together.
4. **Optional check:** As a low-cost parallel option noted in the project README, a small local board (for example, Tang Nano 9K at about $15 or iCEstick at about $30) with a USB power meter could provide an early hardware check before or alongside F2.

## Where everything is saved

The big run results were saved to the main S3 bucket, awsbardguard-709077774137-us-east-1-an, in both the baseline and Bard Guard folders, so each step carries the full record:

- 01-baseline/ and 02-bard-guard-test/ — bard_guard_big_run_2026-11-19_summary.json, bard_guard_big_run_2026-11-19_repeats.csv, bard_guard_big_run_2026-11-19_timeseries.csv, and bard_guard_big_run_2026-11-19_model.txt.
- Code: code/bard_guard_big_run.py in the same bucket.
- GitHub: github.com/GhettoGecko0225-code/Bard-Guard.
- Google Drive: Bard Guard folder — "Bard Guard Weekly Update - Nov 2026.docx".
- S3: awsbardguard-709077774137-us-east-1-an, 03-weekly update/ — "Bard Guard Weekly Update - Nov 2026.docx".

Earlier AWS inventory, for reference: at the November 19, 2026, check there were four S3 buckets and two EC2 instances in us-east-1, both instances stopped at that check — bard-guard-baseline (t3.micro) and HiveOS (t3.xlarge). HiveOS was started for the big run and stopped again afterward.

*Hive Pulse Interactive • Bard Guard — Built by the people, for the people. Free. Open. Not patented.*
