# =============================================================================
# Bard Guard step 4 -- placement (small shell). Read by AWS's
# build_level_1_cl.tcl after small_shell_level_1_fp_cl.xdc (pblock_CL).
# Pattern copied from AWS example cl_dram_hbm_dma (nested pblocks, parent
# pblock_CL). Only whole clock regions that example puts inside the CL.
#
#   Box group 0 (GRP0) -> bottom die (SLR0) main block X0Y0:X3Y3
#   Box group 2 (GRP2) -> top die (SLR2)    X0Y8:X7Y11
#   Groups 1 and 3: free (tool decides; mostly the middle die)
#   Surge readers: SENS0 (X1Y1) + SENS1 (X2Y2) sit INSIDE group 0's area,
#                  SENS2 (X1Y9) + SENS3 (X6Y10) INSIDE group 2's area.
#   "Near"/"far" test: run only group 0 (or only group 2) and compare the
#   readers on the same die vs the other die.
# Each reader needs 48 carry blocks stacked in one column (fits the 60-row
# clock region). EXCLUDE_PLACEMENT keeps box logic out of the reader's own
# clock region, so readers sit next to (all around) the boxes, not on top.
# =============================================================================

create_pblock pblock_BG_G0
resize_pblock pblock_BG_G0 -add {CLOCKREGION_X0Y0:CLOCKREGION_X3Y3}
set_property parent pblock_CL [get_pblocks pblock_BG_G0]
add_cells_to_pblock pblock_BG_G0 [get_cells -hierarchical -filter {NAME =~ WRAPPER/CL/CORE/GRP0}]

create_pblock pblock_BG_G2
resize_pblock pblock_BG_G2 -add {CLOCKREGION_X0Y8:CLOCKREGION_X7Y11}
set_property parent pblock_CL [get_pblocks pblock_BG_G2]
add_cells_to_pblock pblock_BG_G2 [get_cells -hierarchical -filter {NAME =~ WRAPPER/CL/CORE/GRP2}]

create_pblock pblock_BG_S0
resize_pblock pblock_BG_S0 -add {CLOCKREGION_X1Y1:CLOCKREGION_X1Y1}
set_property parent pblock_BG_G0 [get_pblocks pblock_BG_S0]
set_property EXCLUDE_PLACEMENT true [get_pblocks pblock_BG_S0]
add_cells_to_pblock pblock_BG_S0 [get_cells -hierarchical -filter {NAME =~ WRAPPER/CL/SENS0}]

create_pblock pblock_BG_S1
resize_pblock pblock_BG_S1 -add {CLOCKREGION_X2Y2:CLOCKREGION_X2Y2}
set_property parent pblock_BG_G0 [get_pblocks pblock_BG_S1]
set_property EXCLUDE_PLACEMENT true [get_pblocks pblock_BG_S1]
add_cells_to_pblock pblock_BG_S1 [get_cells -hierarchical -filter {NAME =~ WRAPPER/CL/SENS1}]

create_pblock pblock_BG_S2
resize_pblock pblock_BG_S2 -add {CLOCKREGION_X1Y9:CLOCKREGION_X1Y9}
set_property parent pblock_BG_G2 [get_pblocks pblock_BG_S2]
set_property EXCLUDE_PLACEMENT true [get_pblocks pblock_BG_S2]
add_cells_to_pblock pblock_BG_S2 [get_cells -hierarchical -filter {NAME =~ WRAPPER/CL/SENS2}]

create_pblock pblock_BG_S3
resize_pblock pblock_BG_S3 -add {CLOCKREGION_X6Y10:CLOCKREGION_X6Y10}
set_property parent pblock_BG_G2 [get_pblocks pblock_BG_S3]
set_property EXCLUDE_PLACEMENT true [get_pblocks pblock_BG_S3]
add_cells_to_pblock pblock_BG_S3 [get_cells -hierarchical -filter {NAME =~ WRAPPER/CL/SENS3}]

# Surge-reader timing exceptions again at full-design level (same as
# cl_timing_user.xdc; repeated here in case synthesis-level constraints are
# not carried into the linked design).
set_false_path -to [get_cells -quiet -hierarchical -filter {NAME =~ WRAPPER/CL/SENS*/tdc_cap_reg*}]
