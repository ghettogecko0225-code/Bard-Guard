// ============================================================================
// Bard Guard Step 4 -- AXI-Lite register block (shell OCL, AppPF BAR0).
// Hive Pulse Interactive, 2026-11-28. Extends step3/rtl/bard_guard_regs.v;
// every step3 register keeps its address and meaning.
//
// Register map (32-bit, byte addresses, 12-bit decode):
//   0x000 CONTROL (RW) bit0 run, bits2:1 mode (00 baseline, 01 checker-
//                 board, 10 guard), bit3 soft reset (self-clearing pulse;
//                 resets boxes + counters, run ends up 0)
//   0x004 STATUS  (RO) bit0 run, bit1 sensors enabled, bits5:4 shell power
//                 state (sh_cl_pwr_state: 0 normal .. 3 critical)
//   0x008/0x00C A_EDGES lo/hi   0x010/0x014 B_EDGES lo/hi
//   0x018/0x01C GUARD_CORR lo/hi
//   0x020 PERIODS (RO)  0x024 NBOXES (RO)  0x028 ID (RO) 0x42475244 "BGRD"
//   -- new in step 4 --
//   0x02C VERSION (RO) 0x00040001
//   0x030 SPEED   (RW) bits1:0: boxes advance every 1/2/4/8 clocks
//   0x034 DRIFT   (RW) bits1:0: 0 none, 1 half (0..10 steps), 2 full (0..20)
//   0x038 GUARD   (RW) bits2:0: guard clamp in steps (default 2, as step3)
//   0x03C GROUPS  (RW) bits3:0: which 25% box groups run (default 0xF)
//   0x040 BGMODE  (RW) bit0: 1 = drift generator steps every clock (step3
//                 style), 0 = once per period (quiet background)
//   0x044 SENS_CTRL (RW) bit0 sensors accumulate; bit1 clear (self-clearing)
//   0x048 SENS_COARSE (RW) sensor s coarse delay at bits 4s+3:4s
//   0x050..0x05C SENS_THR0..3 (RW) bits8:0: "big dip" threshold per sensor
//   0x060/0x064 RUN_CYCLES lo/hi (RO) clocks the boxes have been running
//   0x06C SCRATCH (RW)
//   0x070 NSENS (RO) number of sensors (4)
//   0x800 + s*0x200 + p*0x100 + w*4 : sensor s statistics window (RO),
//         p = polarity (0 falling, 1 rising), w = word (see bg_tdc.v)
// Writes to read-only addresses are ignored but ACKed OKAY.
// ============================================================================
`timescale 1ns / 1ps

module bg_regs #(
    parameter NBOXES = 32768,
    parameter NSENS  = 4
)(
    input  wire        clk,
    input  wire        rst_n,

    input  wire [31:0] s_awaddr,
    input  wire        s_awvalid,
    output wire        s_awready,
    input  wire [31:0] s_wdata,
    input  wire [3:0]  s_wstrb,
    input  wire        s_wvalid,
    output wire        s_wready,
    output wire [1:0]  s_bresp,
    output wire        s_bvalid,
    input  wire        s_bready,
    input  wire [31:0] s_araddr,
    input  wire        s_arvalid,
    output wire        s_arready,
    output wire [31:0] s_rdata,
    output wire [1:0]  s_rresp,
    output wire        s_rvalid,
    input  wire        s_rready,

    input  wire [1:0]  pwr_state,

    // core control
    output wire        core_run,
    output wire [1:0]  core_mode,
    output wire        core_rst,
    output reg  [1:0]  core_speed,
    output reg  [1:0]  core_dsel,
    output reg  [2:0]  core_gmax,
    output reg  [3:0]  core_grp_en,
    output reg         core_legacy,
    // core readout
    input  wire [63:0] total_a_edges,
    input  wire [63:0] total_b_edges,
    input  wire [63:0] guard_corrections,
    input  wire [31:0] periods,
    input  wire [63:0] run_cycles,
    // sensors
    output reg         sens_en,
    output reg         sens_clr,
    output reg  [15:0] sens_coarse,
    output reg  [4*9-1:0] sens_thr,
    output reg  [6:0]  sens_raddr,
    input  wire [NSENS*32-1:0] sens_rdata
);
    reg       reg_run;
    reg [1:0] reg_mode;
    reg       soft_rst;
    reg [31:0] scratch;
    assign core_run  = reg_run;
    assign core_mode = reg_mode;
    assign core_rst  = ~rst_n | soft_rst;

    // ---- write channel ----
    reg        aw_got, w_got, bvalid_q;
    reg [31:0] awaddr_q, wdata_q;
    assign s_awready = ~aw_got;
    assign s_wready  = ~w_got;
    assign s_bvalid  = bvalid_q;
    assign s_bresp   = 2'b00;
    wire do_write = aw_got && w_got && !bvalid_q;
    wire [11:0] wa = awaddr_q[11:0];

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            aw_got <= 1'b0; w_got <= 1'b0; bvalid_q <= 1'b0;
            reg_run <= 1'b0; reg_mode <= 2'b00; soft_rst <= 1'b0;
            core_speed <= 2'd0; core_dsel <= 2'd2; core_gmax <= 3'd2;
            core_grp_en <= 4'hF; core_legacy <= 1'b1;
            sens_en <= 1'b0; sens_clr <= 1'b0; sens_coarse <= 16'h8888;
            sens_thr <= {4{9'd0}}; scratch <= 32'd0;
        end else begin
            if (soft_rst) begin
                soft_rst <= 1'b0;
                reg_run  <= 1'b0;
            end
            sens_clr <= 1'b0;
            if (s_awvalid && s_awready) begin aw_got <= 1'b1; awaddr_q <= s_awaddr; end
            if (s_wvalid && s_wready)   begin w_got  <= 1'b1; wdata_q  <= s_wdata;  end
            if (do_write) begin
                if (s_wstrb[0]) begin
                    case (wa)
                        12'h000: begin
                            reg_run  <= wdata_q[0];
                            reg_mode <= wdata_q[2:1];
                            if (wdata_q[3]) soft_rst <= 1'b1;
                        end
                        12'h030: core_speed  <= wdata_q[1:0];
                        12'h034: core_dsel   <= wdata_q[1:0];
                        12'h038: core_gmax   <= wdata_q[2:0];
                        12'h03C: core_grp_en <= wdata_q[3:0];
                        12'h040: core_legacy <= wdata_q[0];
                        12'h044: begin sens_en <= wdata_q[0]; sens_clr <= wdata_q[1]; end
                        12'h048: sens_coarse <= wdata_q[15:0];
                        12'h050: sens_thr[0*9 +: 9] <= wdata_q[8:0];
                        12'h054: sens_thr[1*9 +: 9] <= wdata_q[8:0];
                        12'h058: sens_thr[2*9 +: 9] <= wdata_q[8:0];
                        12'h05C: sens_thr[3*9 +: 9] <= wdata_q[8:0];
                        12'h06C: scratch <= wdata_q;
                        default: ;
                    endcase
                end
                bvalid_q <= 1'b1; aw_got <= 1'b0; w_got <= 1'b0;
            end
            if (bvalid_q && s_bready) bvalid_q <= 1'b0;
        end
    end

    // ---- read channel: fixed RLAT clocks from AR to data ----
    localparam RLAT = 8;
    reg        busy, rvalid_q;
    reg [3:0]  cnt;
    reg [11:0] ra;
    reg [31:0] rdata_q;
    (* shreg_extract = "no" *) reg [NSENS*32-1:0] srd_p1, srd_p2;
    assign s_arready = ~busy & ~rvalid_q;
    assign s_rvalid  = rvalid_q;
    assign s_rdata   = rdata_q;
    assign s_rresp   = 2'b00;

    always @(posedge clk) begin
        srd_p1 <= sens_rdata;
        srd_p2 <= srd_p1;
    end

    function [31:0] reg_data;
        input [11:0] a;
        begin
            case (a)
                12'h000: reg_data = {29'd0, reg_mode, reg_run};
                12'h004: reg_data = {26'd0, pwr_state, 2'b00, sens_en, reg_run};
                12'h008: reg_data = total_a_edges[31:0];
                12'h00C: reg_data = total_a_edges[63:32];
                12'h010: reg_data = total_b_edges[31:0];
                12'h014: reg_data = total_b_edges[63:32];
                12'h018: reg_data = guard_corrections[31:0];
                12'h01C: reg_data = guard_corrections[63:32];
                12'h020: reg_data = periods;
                12'h024: reg_data = NBOXES;
                12'h028: reg_data = 32'h42475244;
                12'h02C: reg_data = 32'h00040001;
                12'h030: reg_data = {30'd0, core_speed};
                12'h034: reg_data = {30'd0, core_dsel};
                12'h038: reg_data = {29'd0, core_gmax};
                12'h03C: reg_data = {28'd0, core_grp_en};
                12'h040: reg_data = {31'd0, core_legacy};
                12'h044: reg_data = {31'd0, sens_en};
                12'h048: reg_data = {16'd0, sens_coarse};
                12'h050: reg_data = {23'd0, sens_thr[0*9 +: 9]};
                12'h054: reg_data = {23'd0, sens_thr[1*9 +: 9]};
                12'h058: reg_data = {23'd0, sens_thr[2*9 +: 9]};
                12'h05C: reg_data = {23'd0, sens_thr[3*9 +: 9]};
                12'h060: reg_data = run_cycles[31:0];
                12'h064: reg_data = run_cycles[63:32];
                12'h06C: reg_data = scratch;
                12'h070: reg_data = NSENS;
                default: reg_data = 32'd0;
            endcase
        end
    endfunction

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            busy <= 1'b0; rvalid_q <= 1'b0; cnt <= 4'd0; ra <= 12'd0;
            rdata_q <= 32'd0; sens_raddr <= 7'd0;
        end else begin
            if (s_arvalid && s_arready) begin
                ra <= s_araddr[11:0];
                sens_raddr <= {s_araddr[8], s_araddr[7:2]};   // {p, word}
                busy <= 1'b1;
                cnt <= 4'd0;
            end else if (busy) begin
                cnt <= cnt + 4'd1;
                if (cnt == RLAT-1) begin
                    busy <= 1'b0;
                    rvalid_q <= 1'b1;
                    if (ra[11]) begin
                        if (ra[7:2] > 6'd39) rdata_q <= 32'd0;
                        else rdata_q <= srd_p2[ra[10:9]*32 +: 32];
                    end else
                        rdata_q <= reg_data(ra);
                end
            end
            if (rvalid_q && s_rready) rvalid_q <= 1'b0;
        end
    end
endmodule
