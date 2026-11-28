// SIM ONLY -- plain-Verilog stand-in for cl_bard_guard.sv: the same
// REGS / CORE / SENS0-3 instantiation text (copied by script from the .sv),
// with the shell's OCL port names as plain ports. The AWS shell tie-offs are
// not simulated (they are AWS template code).
`timescale 1ns / 1ps
module sim_cl #(parameter NBOXES = 64) (
  input  wire        clk_main_a0,
  input  wire        rst_main_n,
  input  wire        sh_cl_flr_assert,
  input  wire [1:0]  sh_cl_pwr_state,
  input  wire [31:0] ocl_cl_awaddr, input wire ocl_cl_awvalid, output wire cl_ocl_awready,
  input  wire [31:0] ocl_cl_wdata,  input wire [3:0] ocl_cl_wstrb, input wire ocl_cl_wvalid, output wire cl_ocl_wready,
  output wire [1:0]  cl_ocl_bresp,  output wire cl_ocl_bvalid, input wire ocl_cl_bready,
  input  wire [31:0] ocl_cl_araddr, input wire ocl_cl_arvalid, output wire cl_ocl_arready,
  output wire [31:0] cl_ocl_rdata,  output wire [1:0] cl_ocl_rresp, output wire cl_ocl_rvalid, input wire ocl_cl_rready
);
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
  always @(posedge clk_main_a0) begin
    a_q <= a_edges; b_q <= b_edges; g_q <= g_corr; cyc_q <= cycles; per_q <= nperiods;
  end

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
    .CL     (16)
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

endmodule
