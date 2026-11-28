# Bard Guard step 4 -- synthesis-time user constraints.
# Keep every surge-reader primitive exactly as written (no trimming, no
# merging of the delay line or its capture registers).
set_property DONT_TOUCH true [get_cells -quiet -hierarchical -filter {NAME =~ *SENS*/coarse_dl[*].buf_i}]
set_property DONT_TOUCH true [get_cells -quiet -hierarchical -filter {NAME =~ *SENS*/obs[*].c8}]
