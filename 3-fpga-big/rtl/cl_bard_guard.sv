// ============================================================================
// Bard Guard Step 4 (BIG TEST) -- AWS F2 Custom Logic top level.
// Hive Pulse Interactive, 2026-11-28. Based on step3/rtl/cl_bard_guard.sv
// (built on AWS's CL_TEMPLATE, branch f2; all unused interfaces tied off
// exactly as the template). Differences from step 3:
//   * the core is bg_core (NBOXES default 32768, in 4 placeable groups)
//     with runtime knobs: speed, drift amount, guard strength, groups on,
//     drift-generator background mode
//   * 4 on-chip surge readers (bg_tdc, delay-line voltage-drop sensors),
//     instances SENS0..SENS3 (placed by small_shell_cl_pnr_user.xdc)
//   * the register block is bg_regs (step3 map kept, new registers added)
//   * the shell's power-state pins (sh_cl_pwr_state) are readable
// ============================================================================

module cl_bard_guard
    #(
      parameter EN_DDR = 0,
      parameter EN_HBM = 0,
      parameter NBOXES = 32768
    )
    (
      `include "cl_ports.vh"
    );

`include "cl_id_bard_guard.vh"      // CL ID defines (device 0xF0B6)
`include "cl_bard_guard_defines.vh" // CL_NAME

//=============================================================================
// Interconnect between the register block, the core and the sensors
//=============================================================================
  wire        reg_run;
  wire [1:0]  reg_mode;
  wire        regs_core_rst;
  wire        core_rst;
  wire [1:0]  k_speed, k_dsel;
  wire [2:0]  k_gmax;
  wire [3:0]  k_grp_en;
  wire        k_legacy;
  wire [63:0] a_edges, b_edges, g_corr, cycles;
  wire [31:0] nperiods;
  wire        s_en, s_clr;
  wire [15:0] s_coarse;
  wire [35:0] s_thr;
  wire [6:0]  s_raddr;
  wire [127:0] s_rdata;

  // Core reset: shell reset, function-level reset, or the host's soft reset.
  assign core_rst = regs_core_rst | sh_cl_flr_assert;

  // One register stage between the core's counters and the register block
  // (they may sit on different chip dies).
  (* shreg_extract = "no" *) reg [63:0] a_q, b_q, g_q, cyc_q;
  (* shreg_extract = "no" *) reg [31:0] per_q;
  always_ff @(posedge clk_main_a0) begin
    a_q <= a_edges; b_q <= b_edges; g_q <= g_corr; cyc_q <= cycles; per_q <= nperiods;
  end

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

  bg_regs #(
    .NBOXES (NBOXES),
    .NSENS  (4)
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
    .pwr_state      (sh_cl_pwr_state),
    .core_run       (reg_run),
    .core_mode      (reg_mode),
    .core_rst       (regs_core_rst),
    .core_speed     (k_speed),
    .core_dsel      (k_dsel),
    .core_gmax      (k_gmax),
    .core_grp_en    (k_grp_en),
    .core_legacy    (k_legacy),
    .total_a_edges  (a_q),
    .total_b_edges  (b_q),
    .guard_corrections (g_q),
    .periods        (per_q),
    .run_cycles     (cyc_q),
    .sens_en        (s_en),
    .sens_clr       (s_clr),
    .sens_coarse    (s_coarse),
    .sens_thr       (s_thr),
    .sens_raddr     (s_raddr),
    .sens_rdata     (s_rdata)
  );

//=============================================================================
// BARD GUARD CORE -- the tiled checkerboard itself (4 groups of boxes).
//=============================================================================

  (* keep_hierarchy = "yes" *)
  bg_core #(
    .NBOXES (NBOXES),
    .CL     (64)
  ) CORE (
    .clk               (clk_main_a0),
    .rst               (core_rst),
    .run               (reg_run),
    .mode              (reg_mode),
    .speed             (k_speed),
    .dsel              (k_dsel),
    .gmax              (k_gmax),
    .grp_en            (k_grp_en),
    .legacy            (k_legacy),
    .total_a_edges     (a_edges),
    .total_b_edges     (b_edges),
    .guard_corrections (g_corr),
    .periods           (nperiods),
    .run_cycles        (cycles)
  );

//=============================================================================
// SURGE READERS -- 4 delay-line voltage-drop sensors (see bg_tdc.v).
// SENS0/SENS1 are placed inside box group 0's region (bottom die),
// SENS2/SENS3 inside box group 2's region (top die): near vs far.
//=============================================================================

  (* keep_hierarchy = "yes" *)
  bg_tdc SENS0 (.clk(clk_main_a0), .coarse(s_coarse[3:0]),   .thr(s_thr[8:0]),
                .sen(s_en), .sclr(s_clr), .raddr(s_raddr), .rdata(s_rdata[31:0]));
  (* keep_hierarchy = "yes" *)
  bg_tdc SENS1 (.clk(clk_main_a0), .coarse(s_coarse[7:4]),   .thr(s_thr[17:9]),
                .sen(s_en), .sclr(s_clr), .raddr(s_raddr), .rdata(s_rdata[63:32]));
  (* keep_hierarchy = "yes" *)
  bg_tdc SENS2 (.clk(clk_main_a0), .coarse(s_coarse[11:8]),  .thr(s_thr[26:18]),
                .sen(s_en), .sclr(s_clr), .raddr(s_raddr), .rdata(s_rdata[95:64]));
  (* keep_hierarchy = "yes" *)
  bg_tdc SENS3 (.clk(clk_main_a0), .coarse(s_coarse[15:12]), .thr(s_thr[35:27]),
                .sen(s_en), .sclr(s_clr), .raddr(s_raddr), .rdata(s_rdata[127:96]));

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
