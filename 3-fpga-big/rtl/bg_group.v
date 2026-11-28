// ============================================================================
// Bard Guard Step 4 -- one group (25% of the boxes), NC clusters.
// Hive Pulse Interactive, 2026-11-28.
//
// The group is the unit the host switches on/off ("boxes-on" sweep) and the
// unit that gets its own placement region (pblock) on the chip, so the
// surge readers can be near or far from the boxes that are running.
// Control arrives through PIPE register stages (they also carry signals
// across chip-die (SLR) boundaries) and the per-period counts leave through
// a pipelined adder tree. Every cluster sees identical latency.
// ============================================================================
`timescale 1ns / 1ps

module bg_group #(
    parameter NC    = 128,      // clusters in this group
    parameter CL    = 64,       // boxes per cluster
    parameter BASE  = 0,        // global index of the group's first box
    parameter PIPE  = 3         // control pipeline stages into the group
)(
    input  wire        clk,
    input  wire        rst,
    input  wire        en,
    input  wire        inv,
    input  wire        gmode,
    input  wire [1:0]  dsel,
    input  wire [2:0]  gmax,
    input  wire        legacy,
    input  wire        step,
    input  wire        tick,
    output wire [$clog2(CL+1)+((NC>1)?$clog2(NC):0)-1:0] sum_a,
    output wire [$clog2(CL+1)+((NC>1)?$clog2(NC):0)-1:0] sum_b,
    output wire [$clog2(CL+1)+((NC>1)?$clog2(NC):0)-1:0] sum_g,
    output wire        sum_v
);
    localparam CW = $clog2(CL+1);
    localparam CTW = 14;   // rst en inv gmode dsel(2) gmax(3) legacy step tick + 1 spare

    // ---- control pipeline (no SRLs: real registers, can cross SLRs) ----
    wire [CTW-1:0] cin = {1'b0, rst, en, inv, gmode, dsel, gmax, legacy, step, tick, 1'b0};
    (* shreg_extract = "no" *) reg [CTW-1:0] cp [0:PIPE-1];
    integer s;
    always @(posedge clk) begin
        cp[0] <= cin;
        for (s = 1; s < PIPE; s = s + 1) cp[s] <= cp[s-1];
    end
    wire [CTW-1:0] c = cp[PIPE-1];
    wire c_rst = c[12], c_en = c[11], c_inv = c[10], c_gmode = c[9];
    wire [1:0] c_dsel = c[8:7];
    wire [2:0] c_gmax = c[6:4];
    wire c_legacy = c[3], c_step = c[2], c_tick = c[1];

    // ---- clusters ----
    wire [NC*CW-1:0] ca, cb, cg;
    wire [NC-1:0]    cdone;
    genvar i;
    generate
        for (i = 0; i < NC; i = i + 1) begin : cl
            bg_cluster #(.CL(CL), .BASE(BASE + i*CL)) cl_i (
                .clk(clk), .rst(c_rst), .en(c_en), .inv(c_inv), .gmode(c_gmode),
                .dsel(c_dsel), .gmax(c_gmax), .legacy(c_legacy),
                .step(c_step), .tick(c_tick),
                .cnt_a(ca[i*CW +: CW]), .cnt_b(cb[i*CW +: CW]), .cnt_g(cg[i*CW +: CW]),
                .done(cdone[i])
            );
        end
    endgenerate

    // ---- per-period sums (all clusters finish on the same clock) ----
    wire va, vb, vg;
    bg_sumtree #(.N(NC), .W(CW)) ta (.clk(clk), .din(ca), .vin(cdone[0]), .sum(sum_a), .vout(va));
    bg_sumtree #(.N(NC), .W(CW)) tb (.clk(clk), .din(cb), .vin(cdone[0]), .sum(sum_b), .vout(vb));
    bg_sumtree #(.N(NC), .W(CW)) tg (.clk(clk), .din(cg), .vin(cdone[0]), .sum(sum_g), .vout(vg));
    assign sum_v = va;
endmodule
