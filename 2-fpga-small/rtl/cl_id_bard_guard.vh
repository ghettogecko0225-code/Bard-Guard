// Bard Guard CL ID defines. Vendor 0x1D0F is Amazon; the valid device
// range for it is 0xF000-0xF0FF. 0xF0B6 is Bard Guard's device ID.
// Subsystem IDs are copied from AWS's CL_TEMPLATE (any nonzero is valid).
`ifndef CL_ID_BARD_GUARD
`define CL_ID_BARD_GUARD

  `define CL_SH_ID0       32'hF0B6_1D0F
  `define CL_SH_ID1       32'h1D51_FEDC

`endif
