# Bard Guard

**Built by the people, for the people. Free. Open. Not patented.**

Creator: Kevin Neely — Caldwell, ID — Hive Pulse Interactive  
Built with: Meta AI + free tools only  
Status: HIVE PULSE INTERACTIVE RESEARCH. NOT a non-profit yet. HPI will make a non-profit eventually, but right now this is strictly HPI research toward that.  
GitHub: github.com/GhettoGecko0225-code/Bard-Guard  

## THE IDEA IN ONE LINE

Tiled, double-sided, stacked, self-powered checkerboard that cancels heat at birth — every Black/White pair boxed with its own guard, stacked on double-sided wafers, wrapped in a discharge net that powers the guards with recycled energy.  

## 1. CORE IDEA

Chips get hot because switches fire and waste heat. Everyone tries to cool it AFTER with fans and liquid.  
We try to cancel it AT BIRTH.  
Checkerboard: Black (ON) next to White (OFF)  
They fire opposite — 180 degrees apart  
Their waves cancel, like noise-canceling headphones  
A Bard Guard holds them 180 degrees apart so they don't drift  
Master bard whose song stops the flow.  

## 2. TILED BOX — Every Pair Gets Its Own Guard

Old version: One big guard watching 1000 switches = drift, clock skew, silicon expands.  
New version: Box around EVERY pair  
[ Black + White + Mini Guard ]  
Stamp that box a million times.  
Why better: Guard only watches 2 neighbors 20nm away. If one box fails, others keep going — hive style, not orchestra.  
Tradeoff: Guard must be DUMB simple. Not a core. Just a tiny phase inverter + wire, maybe 2 transistors. If guard is complex, overhead kills it.  
Question to test: How small can the guard be and still hold 180 degrees?  

## 3. STACKING

If every box cancels itself, each layer is cold.  
So we can stack: Logic / RAM / Logic / RAM  
Normal chips can't stack because heat stacks and melts. Ours stays cold per tile, so the stack stays cold.  

## 4. DOUBLE-SIDED WAFERS

Silicon wafer (not silicone — silicone is rubber) is grown as a cylinder and sliced like salami. That's why it's round, not hexagon.  
Today we only use ONE side. Back side is dead, just holds it.  
Our fix:  
Bottom disc: EMPTY — just base, mechanical mount, no active components  
Other discs: DOUBLE-SIDED — chips on top AND bottom  
2x density, same stack  

## 5. DISCHARGE HARVEST NET — THE MESH NET

This is the NEW part missing from the old files.  
Guards need power. We don't want to pay for it from the wall.  
Wrap the whole stack in a mesh cage / discharge harvest net:  
Stack flips → makes stray EM, sparks, fuzz, noise  
Net catches it (like a Faraday cage)  
Rectifies it to a little DC trickle  
Feeds it back to ONLY the Bard Guards  
Guards live off the crumbs. Box = [ Black + White + Guard powered by the Box's own trash ]  
Flow: Energy out from stack → Net → Recycled power back to Guards  

## 6. POWER — UNTESTED, HONEST NUMBERS

**Update Nov 28, 2026:** Testing has started — computer sim, chip logic sim and a real FPGA design on AWS F2. See [RESULTS.md](RESULTS.md) for the real numbers. Anything below is the original hypothesis, NOT a fact.  
Normal M40: 250W  
Hypothesis IF theory works: Bard Guard M40 same speed, same cores could be lower because:  
Less waste = could run at lower voltage (power is V squared)  
Guards powered by net, not wall  
Shorter wires from stacking + double-sided  
We will NOT claim 130W or 35% until we test. Test plan is in the AWS Test Plan doc in this folder.  

## 7. HOW WE PROVE IT — RECYCLE + FPGA + AWS

Don't fab a new chip first. Recycle + FPGA + AWS.  
Recycle an M40 — $150-200 used:  
Can't rewire inside, it's locked  
Put small FPGA between M40 and power that acts as guard  
Wrap card in discharge net  
Undervolt + run BitNet / Matryoshka  
Now it's a recycled M40 running VIKI / ADU locally  
Prove it on FPGA — $30-60 total:  
Tang Nano 9K ~$15, or iCEstick ~$30  
USB power meter ~$10  
Wires / breadboard ~$10  
Test: 2 switches normal vs 2 switches checkerboard + guard  
AWS — HPI has $1,120 in AWS startup credits:  
S3 = AWS storage, like Google Drive but in AWS, for test logs and files  
EC2 = computer in cloud to run sims without tying up local PC  
F1 = real FPGA in cloud, ~$1.65/hr, rent by hour to test  
PC stays on other HPI R&D, AWS does Bard Guard tests in parallel  
Path: $30 FPGA → $15k shuttle → $2M full fab. We don't need $2M to prove it.  

## 8. WHERE THIS IS GOING

Posted free, got traction but no real builders. Hard to collab with just a post.  
Plan: HPI research now, HPI will form Bard Guard Non-Profit eventually when life calms down. That non-profit will be the real org people can join — board, engineers, energy folks, GDC SF March 1-4, 2027.  
Until then: Strictly Hive Pulse Interactive. Still free, open, built by the people.  

## 9. ADU CONNECTION

Apeirion = boundless, infinite. Dodeca = 12-sided. Universe = whole thing.  
ADU is a living-world RPG + 1M-card TCG, generated locally by VIKI, No Subscriptions, No FOMO.  
Bard Guard is the open hardware to make living worlds run cold on consumer hardware.  

## CONTACT

Kevin Neely  
Caldwell, ID  
Hive Pulse Interactive — hivepulseinteractive.com  
If you want in, DM Kevin. Comment IN.  
If you think it's dumb, tell us why — that helps too.  
Let's actually build it, and actually test it.


## License — free and open

Anyone can use, copy, change, build and sell Bard Guard, including companies. The rule: keep the credit, and if you share or sell something built from it, your changes have to be open too. Nobody can take it and lock it up.

| What | License | File |
|---|---|---|
| Hardware designs (chip logic / RTL, layouts, schematics) | CERN Open Hardware Licence v2 – Strongly Reciprocal | [LICENSE](LICENSE) |
| Software (scripts, test benches, tools) | GNU General Public License v3.0 | [LICENSE-CODE](LICENSE-CODE) |
| Papers, docs, images, updates | Creative Commons Attribution-ShareAlike 4.0 (CC BY-SA 4.0) | [LICENSE-DOCS](LICENSE-DOCS) |

**Not patented.** See [PATENT-PLEDGE.md](PATENT-PLEDGE.md).

Copyright © 2026 Kevin Neely / Hive Pulse Interactive
