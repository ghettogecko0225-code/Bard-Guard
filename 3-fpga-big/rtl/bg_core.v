// ============================================================================
// Bard Guard Step 4 -- core: 4 groups of boxes + shared control + totals.
// Hive Pulse Interactive, 2026-11-28.
//
// NBOXES = 4 groups x NC clusters x CL boxes. Groups are instantiated by
// name (GRP0..GRP3) so the placement constraints can find them.
//
// Runtime knobs (from bg_regs):
//   run          boxes run (run=0: everything static = "boxes off")
//   mode         00 baseline, 01 checkerboard, 10 guard
//   speed        boxes advance every 1/2/4/8 clocks (0..3)
//   dsel         drift none / half / full
//   gmax         guard clamp (steps)
//   grp_en[3:0]  which 25% groups run
//   legacy       drift generator steps every clock (step3 style, adds
//                background switching) vs once per period (quiet)
// Readout (64-bit, cleared by soft reset): A rising edges, B rising
// edges, guard corrections (all whole-array, counted per period), periods,
// and clock cycles while running.
// ============================================================================
`timescale 1ns / 1ps

module bg_core #(
    parameter NBOXES = 32768,
    parameter CL     = 64
)(
    input  wire        clk,
    input  wire        rst,          // synchronous, active high
    input  wire        run,
    input  wire [1:0]  mode,
    input  wire [1:0]  speed,
    input  wire [1:0]  dsel,
    input  wire [2:0]  gmax,
    input  wire [3:0]  grp_en,
    input  wire        legacy,
    output reg  [63:0] total_a_edges,
    output reg  [63:0] total_b_edges,
    output reg  [63:0] guard_corrections,
    output reg  [31:0] periods,
    output reg  [63:0] run_cycles
);
    localparam NC  = NBOXES / (4 * CL);
    localparam CW  = $clog2(CL+1);
    localparam GW  = CW + ((NC > 1) ? $clog2(NC) : 0);

    // ---- control registers (one clock after the register block) ----
    reg run_q, rst_q;
    reg [1:0] mode_q, speed_q, dsel_q;
    reg [2:0] gmax_q;
    reg [3:0] en_q;
    reg legacy_q;
    always @(posedge clk) begin
        rst_q <= rst; run_q <= run & ~rst; mode_q <= mode; speed_q <= speed;
        dsel_q <= dsel; gmax_q <= gmax; en_q <= grp_en; legacy_q <= legacy;
    end

    // ---- speed divider + global phase: step every 1/2/4/8 clocks ----
    reg [2:0] div;
    reg [7:0] gph;
    reg       step, tick;
    wire step_now = run_q && ((div & ((3'd1 << speed_q) - 3'd1)) == 3'd0);
    always @(posedge clk) begin
        if (rst_q) begin
            div <= 3'd0; gph <= 8'd0; step <= 1'b0; tick <= 1'b0;
        end else begin
            if (run_q) div <= div + 3'd1;
            step <= step_now;
            tick <= step_now && (gph == 8'hFF);
            if (step_now) gph <= gph + 8'd1;
        end
    end
    // NOTE: 'step'/'tick' are registered one clock after gph moves; the
    // clusters' own ph copies are reset together with gph and advance on
    // the same step pulses, so tick lands exactly on their 255 -> 0 wrap.

    wire inv   = (mode_q != 2'b00);
    wire gmode = (mode_q == 2'b10);

    // run_q/legacy gate: legacy LFSR stepping only while running
    wire legacy_run = legacy_q & run_q;

    wire [GW-1:0] sa0, sb0, sg0, sa1, sb1, sg1, sa2, sb2, sg2, sa3, sb3, sg3;
    wire v0, v1, v2, v3;

    (* keep_hierarchy = "yes" *)
    bg_group #(.NC(NC), .CL(CL), .BASE(0*NC*CL)) GRP0 (
        .clk(clk), .rst(rst_q), .en(en_q[0]), .inv(inv), .gmode(gmode), .dsel(dsel_q),
        .gmax(gmax_q), .legacy(legacy_run), .step(step), .tick(tick),
        .sum_a(sa0), .sum_b(sb0), .sum_g(sg0), .sum_v(v0));
    (* keep_hierarchy = "yes" *)
    bg_group #(.NC(NC), .CL(CL), .BASE(1*NC*CL)) GRP1 (
        .clk(clk), .rst(rst_q), .en(en_q[1]), .inv(inv), .gmode(gmode), .dsel(dsel_q),
        .gmax(gmax_q), .legacy(legacy_run), .step(step), .tick(tick),
        .sum_a(sa1), .sum_b(sb1), .sum_g(sg1), .sum_v(v1));
    (* keep_hierarchy = "yes" *)
    bg_group #(.NC(NC), .CL(CL), .BASE(2*NC*CL)) GRP2 (
        .clk(clk), .rst(rst_q), .en(en_q[2]), .inv(inv), .gmode(gmode), .dsel(dsel_q),
        .gmax(gmax_q), .legacy(legacy_run), .step(step), .tick(tick),
        .sum_a(sa2), .sum_b(sb2), .sum_g(sg2), .sum_v(v2));
    (* keep_hierarchy = "yes" *)
    bg_group #(.NC(NC), .CL(CL), .BASE(3*NC*CL)) GRP3 (
        .clk(clk), .rst(rst_q), .en(en_q[3]), .inv(inv), .gmode(gmode), .dsel(dsel_q),
        .gmax(gmax_q), .legacy(legacy_run), .step(step), .tick(tick),
        .sum_a(sa3), .sum_b(sb3), .sum_g(sg3), .sum_v(v3));

    // ---- bring the 4 group sums home (2 stages for SLR crossings) ----
    (* shreg_extract = "no" *) reg [GW-1:0] pa [0:3][0:1];
    (* shreg_extract = "no" *) reg [GW-1:0] pb [0:3][0:1];
    (* shreg_extract = "no" *) reg [GW-1:0] pg [0:3][0:1];
    (* shreg_extract = "no" *) reg [1:0] pv;
    always @(posedge clk) begin
        pa[0][0] <= sa0; pa[1][0] <= sa1; pa[2][0] <= sa2; pa[3][0] <= sa3;
        pb[0][0] <= sb0; pb[1][0] <= sb1; pb[2][0] <= sb2; pb[3][0] <= sb3;
        pg[0][0] <= sg0; pg[1][0] <= sg1; pg[2][0] <= sg2; pg[3][0] <= sg3;
        pa[0][1] <= pa[0][0]; pa[1][1] <= pa[1][0]; pa[2][1] <= pa[2][0]; pa[3][1] <= pa[3][0];
        pb[0][1] <= pb[0][0]; pb[1][1] <= pb[1][0]; pb[2][1] <= pb[2][0]; pb[3][1] <= pb[3][0];
        pg[0][1] <= pg[0][0]; pg[1][1] <= pg[1][0]; pg[2][1] <= pg[2][0]; pg[3][1] <= pg[3][0];
        pv <= {pv[0], v0};
    end
    reg [GW+1:0] ta, tb, tg;
    reg          tv;
    always @(posedge clk) begin
        ta <= pa[0][1] + pa[1][1] + pa[2][1] + pa[3][1];
        tb <= pb[0][1] + pb[1][1] + pb[2][1] + pb[3][1];
        tg <= pg[0][1] + pg[1][1] + pg[2][1] + pg[3][1];
        tv <= pv[1];
    end

    always @(posedge clk) begin
        if (rst_q) begin
            total_a_edges <= 64'd0; total_b_edges <= 64'd0;
            guard_corrections <= 64'd0; periods <= 32'd0; run_cycles <= 64'd0;
        end else begin
            if (run_q) run_cycles <= run_cycles + 64'd1;
            if (tick)  periods <= periods + 32'd1;
            if (tv) begin
                total_a_edges     <= total_a_edges + ta;
                total_b_edges     <= total_b_edges + tb;
                guard_corrections <= guard_corrections + tg;
            end
        end
    end
endmodule
