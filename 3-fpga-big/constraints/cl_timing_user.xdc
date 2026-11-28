# Bard Guard step 4 -- timing exceptions.
# The surge readers (bg_tdc) measure HOW FAR a clock edge travels down a
# delay line in one clock: the path launch FF -> LUT1 buffers -> CARRY8
# line -> tdc_cap is deliberately not met (it is the measurement), and its
# capture registers are followed by a second register (tdc_sync,
# ASYNC_REG). Exclude that path from timing analysis.
set_false_path -to [get_cells -quiet -hierarchical -filter {NAME =~ *SENS*/tdc_cap_reg*}]
# The coarse-select registers only change while the host recalibrates.
set_false_path -from [get_cells -quiet -hierarchical -filter {NAME =~ *SENS*/coarse_q_reg*}] -to [get_cells -quiet -hierarchical -filter {NAME =~ *SENS*/tdc_cap_reg*}]
