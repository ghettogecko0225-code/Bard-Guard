// ============================================================================
// Bard Guard -- AWS F2 Custom Logic top level.
// Hive Pulse Interactive, Step 3 FPGA design, 2026-11-20.
//
// Built on AWS's CL_TEMPLATE (hdk/cl/examples/CL_TEMPLATE, branch f2):
// the tie-offs for every interface we do not use (PCIM, PCIS, SDA, DDR
// stats, interrupts, Virtual JTAG, HBM, PCIe) are copied from the template
// unchanged. The two things that differ from the template:
//
//   * OCL (the host register interface, AppPF BAR0) is IMPLEMENTED here
//     instead of tied off: it wires to bard_guard_regs, the AXI-Lite
//     register block for the Bard Guard core.
//   * The core itself: bard_guard_top, NBOXES boxes (default 1024) of
//     two switches + one guard, running on the shell main clock.
//
// Host control (fpga-pci peek/poke on BAR0), see bard_guard_regs.v:
//   0x00 CONTROL  run / mode / soft reset
//   0x04 STATUS   run
//   0x08-0x1C     64-bit edge + guard-correction counters (lo/hi)
//   0x20 PERIODS  0x24 NBOXES  0x28 ID ("BGRD")
//
// This file is SystemVerilog and is built by Vivado in the HDK on the F2
// build machine -- it is NOT compiled by Icarus locally. The behavioural
// parts (the core, the register block) are plain Verilog and are unit
// tested locally; this file is a thin integration layer over AWS's own
// template, reviewed line by line against it.
// ============================================================================

module cl_bard_guard
    #(
      parameter EN_DDR = 0,
      parameter EN_HBM = 0,
      parameter NBOXES = 1024
    )
    (
      `include "cl_ports.vh"
    );

`include "cl_id_bard_guard.vh"      // CL ID defines (device 0xF0B6)
`include "cl_bard_guard_defines.vh" // CL_NAME

//=============================================================================
// Interconnect between the register block and the core
//=============================================================================
  wire        reg_run;
  wire [1:0]  reg_mode;
  wire        regs_core_rst;
  wire        core_rst;
  wire [63:0] a_edges, b_edges, g_corr;
  wire        period_tick;

  // Core reset: shell reset, function-level reset, or the host's soft reset.
  assign core_rst = regs_core_rst | sh_cl_flr_assert;

//=============================================================================
// GLOBALS
//=============================================================================

  always_comb begin
     cl_sh_flr_done    = 'b1;
     cl_sh_status0     = 'b0;
     cl_sh_status1     = 'b0;
     cl_sh_status2     = 'b0;
     cl_sh_id0         = `CL_SH_ID0;
     cl_sh_id1         = `CL_SH_ID1;
     cl_sh_status_vled = {15'b0, reg_run}; // LED 0 = core running
     cl_sh_dma_wr_full = 'b0;
     cl_sh_dma_rd_full = 'b0;
  end


//=============================================================================
// PCIM
//=============================================================================

  // Cause Protocol Violations
  always_comb begin
    cl_sh_pcim_awaddr  = 'b0;
    cl_sh_pcim_awsize  = 'b0;
    cl_sh_pcim_awburst = 'b0;
    cl_sh_pcim_awvalid = 'b0;

    cl_sh_pcim_wdata   = 'b0;
    cl_sh_pcim_wstrb   = 'b0;
    cl_sh_pcim_wlast   = 'b0;
    cl_sh_pcim_wvalid  = 'b0;

    cl_sh_pcim_araddr  = 'b0;
    cl_sh_pcim_arsize  = 'b0;
    cl_sh_pcim_arburst = 'b0;
    cl_sh_pcim_arvalid = 'b0;
  end

  // Remaining CL Output Ports
  always_comb begin
    cl_sh_pcim_awid    = 'b0;
    cl_sh_pcim_awlen   = 'b0;
    cl_sh_pcim_awcache = 'b0;
    cl_sh_pcim_awlock  = 'b0;
    cl_sh_pcim_awprot  = 'b0;
    cl_sh_pcim_awqos   = 'b0;
    cl_sh_pcim_awuser  = 'b0;

    cl_sh_pcim_wid     = 'b0;
    cl_sh_pcim_wuser   = 'b0;

    cl_sh_pcim_arid    = 'b0;
    cl_sh_pcim_arlen   = 'b0;
    cl_sh_pcim_arcache = 'b0;
    cl_sh_pcim_arlock  = 'b0;
    cl_sh_pcim_arprot  = 'b0;
    cl_sh_pcim_arqos   = 'b0;
    cl_sh_pcim_aruser  = 'b0;

    cl_sh_pcim_rready  = 'b0;
  end

//=============================================================================
// PCIS
//=============================================================================

  // Cause Protocol Violations
  always_comb begin
    cl_sh_dma_pcis_bresp   = 'b0;
    cl_sh_dma_pcis_rresp   = 'b0;
    cl_sh_dma_pcis_rvalid  = 'b0;
  end

  // Remaining CL Output Ports
  always_comb begin
    cl_sh_dma_pcis_awready = 'b0;

    cl_sh_dma_pcis_wready  = 'b0;

    cl_sh_dma_pcis_bid     = 'b0;
    cl_sh_dma_pcis_bvalid  = 'b0;

    cl_sh_dma_pcis_arready  = 'b0;

    cl_sh_dma_pcis_rid     = 'b0;
    cl_sh_dma_pcis_rdata   = 'b0;
    cl_sh_dma_pcis_rlast   = 'b0;
    cl_sh_dma_pcis_ruser   = 'b0;
  end

//=============================================================================
// OCL -- host register interface (AppPF BAR0), implemented.
//=============================================================================

  bard_guard_regs #(
    .NBOXES (NBOXES)
  ) REGS (
    .clk            (clk_main_a0),
    .rst_n          (rst_main_n),
    .s_awaddr       (ocl_cl_awaddr),
    .s_awvalid      (ocl_cl_awvalid),
    .s_awready      (cl_ocl_awready),
    .s_wdata        (ocl_cl_wdata),
    .s_wstrb        (ocl_cl_wstrb),
    .s_wvalid       (ocl_cl_wvalid),
    .s_wready       (cl_ocl_wready),
    .s_bresp        (cl_ocl_bresp),
    .s_bvalid       (cl_ocl_bvalid),
    .s_bready       (ocl_cl_bready),
    .s_araddr       (ocl_cl_araddr),
    .s_arvalid      (ocl_cl_arvalid),
    .s_arready      (cl_ocl_arready),
    .s_rdata        (cl_ocl_rdata),
    .s_rresp        (cl_ocl_rresp),
    .s_rvalid       (cl_ocl_rvalid),
    .s_rready       (ocl_cl_rready),
    .core_run       (reg_run),
    .core_mode      (reg_mode),
    .core_rst       (regs_core_rst),
    .total_a_edges  (a_edges),
    .total_b_edges  (b_edges),
    .guard_corrections (g_corr),
    .period_tick    (period_tick)
  );

//=============================================================================
// BARD GUARD CORE -- the tiled checkerboard itself.
//=============================================================================

  bard_guard_top #(
    .NBOXES (NBOXES)
  ) CORE (
    .clk              (clk_main_a0),
    .rst              (core_rst),
    .run              (reg_run),
    .mode             (reg_mode),
    .sw_a_bus         (),
    .sw_b_bus         (),
    .guard_bus        (),
    .err_flat         (),
    .total_a_edges    (a_edges),
    .total_b_edges    (b_edges),
    .guard_corrections (g_corr),
    .period_tick      (period_tick)
  );

//=============================================================================
// SDA
//=============================================================================

  // Cause Protocol Violations
  always_comb begin
    cl_sda_bresp   = 'b0;
    cl_sda_rresp   = 'b0;
    cl_sda_rvalid  = 'b0;
  end

  // Remaining CL Output Ports
  always_comb begin
    cl_sda_awready = 'b0;
    cl_sda_wready  = 'b0;

    cl_sda_bvalid = 'b0;

    cl_sda_arready = 'b0;

    cl_sda_rdata   = 'b0;
  end

//=============================================================================
// SH_DDR
//=============================================================================

   sh_ddr
     #(
       .DDR_PRESENT (EN_DDR)
       )
   SH_DDR
     (
      .clk                       (clk_main_a0 ),
      .rst_n                     (            ),
      .stat_clk                  (clk_main_a0 ),
      .stat_rst_n                (            ),
      .CLK_DIMM_DP               (CLK_DIMM_DP ),
      .CLK_DIMM_DN               (CLK_DIMM_DN ),
      .M_ACT_N                   (M_ACT_N     ),
      .M_MA                      (M_MA        ),
      .M_BA                      (M_BA        ),
      .M_BG                      (M_BG        ),
      .M_CKE                     (M_CKE       ),
      .M_ODT                     (M_ODT       ),
      .M_CS_N                    (M_CS_N      ),
      .M_CLK_DN                  (M_CLK_DN    ),
      .M_CLK_DP                  (M_CLK_DP    ),
      .M_PAR                     (M_PAR       ),
      .M_DQ                      (M_DQ        ),
      .M_ECC                     (M_ECC       ),
      .M_DQS_DP                  (M_DQS_DP    ),
      .M_DQS_DN                  (M_DQS_DN    ),
      .cl_RST_DIMM_N             (RST_DIMM_N  ),
      .cl_sh_ddr_axi_awid        (            ),
      .cl_sh_ddr_axi_awaddr      (            ),
      .cl_sh_ddr_axi_awlen       (            ),
      .cl_sh_ddr_axi_awsize      (            ),
      .cl_sh_ddr_axi_awvalid     (            ),
      .cl_sh_ddr_axi_awburst     (            ),
      .cl_sh_ddr_axi_awuser      (            ),
      .cl_sh_ddr_axi_awready     (            ),
      .cl_sh_ddr_axi_wdata       (            ),
      .cl_sh_ddr_axi_wstrb       (            ),
      .cl_sh_ddr_axi_wlast       (            ),
      .cl_sh_ddr_axi_wvalid      (            ),
      .cl_sh_ddr_axi_wready      (            ),
      .cl_sh_ddr_axi_bid         (            ),
      .cl_sh_ddr_axi_bresp       (            ),
      .cl_sh_ddr_axi_bvalid      (            ),
      .cl_sh_ddr_axi_bready      (            ),
      .cl_sh_ddr_axi_arid        (            ),
      .cl_sh_ddr_axi_araddr      (            ),
      .cl_sh_ddr_axi_arlen       (            ),
      .cl_sh_ddr_axi_arsize      (            ),
      .cl_sh_ddr_axi_arvalid     (            ),
      .cl_sh_ddr_axi_arburst     (            ),
      .cl_sh_ddr_axi_aruser      (            ),
      .cl_sh_ddr_axi_arready     (            ),
      .cl_sh_ddr_axi_rid         (            ),
      .cl_sh_ddr_axi_rdata       (            ),
      .cl_sh_ddr_axi_rresp       (            ),
      .cl_sh_ddr_axi_rlast       (            ),
      .cl_sh_ddr_axi_rvalid      (            ),
      .cl_sh_ddr_axi_rready      (            ),
      .sh_ddr_stat_bus_addr      (            ),
      .sh_ddr_stat_bus_wdata     (            ),
      .sh_ddr_stat_bus_wr        (            ),
      .sh_ddr_stat_bus_rd        (            ),
      .sh_ddr_stat_bus_ack       (            ),
      .sh_ddr_stat_bus_rdata     (            ),
      .ddr_sh_stat_int           (            ),
      .sh_cl_ddr_is_ready        (            )
      );

  always_comb begin
    cl_sh_ddr_stat_ack   = 'b0;
    cl_sh_ddr_stat_rdata = 'b0;
    cl_sh_ddr_stat_int   = 'b0;
  end

//=============================================================================
// USER-DEFIEND INTERRUPTS
//=============================================================================

  always_comb begin
    cl_sh_apppf_irq_req = 'b0;
  end

//=============================================================================
// VIRTUAL JTAG
//=============================================================================

  always_comb begin
    tdo = 'b0;
  end

//=============================================================================
// HBM MONITOR IO
//=============================================================================

  always_comb begin
    hbm_apb_paddr_1   = 'b0;
    hbm_apb_pprot_1   = 'b0;
    hbm_apb_psel_1    = 'b0;
    hbm_apb_penable_1 = 'b0;
    hbm_apb_pwrite_1  = 'b0;
    hbm_apb_pwdata_1  = 'b0;
    hbm_apb_pstrb_1   = 'b0;
    hbm_apb_pready_1  = 'b0;
    hbm_apb_prdata_1  = 'b0;
    hbm_apb_pslverr_1 = 'b0;

    hbm_apb_paddr_0   = 'b0;
    hbm_apb_pprot_0   = 'b0;
    hbm_apb_psel_0    = 'b0;
    hbm_apb_penable_0 = 'b0;
    hbm_apb_pwrite_0  = 'b0;
    hbm_apb_pwdata_0  = 'b0;
    hbm_apb_pstrb_0   = 'b0;
    hbm_apb_pready_0  = 'b0;
    hbm_apb_prdata_0  = 'b0;
    hbm_apb_pslverr_0 = 'b0;
  end

//=============================================================================
//
//=============================================================================

  always_comb begin
    PCIE_EP_TXP    = 'b0;
    PCIE_EP_TXN    = 'b0;

    PCIE_RP_PERSTN = 'b0;
    PCIE_RP_TXP    = 'b0;
    PCIE_RP_TXN    = 'b0;
  end

endmodule // cl_bard_guard
