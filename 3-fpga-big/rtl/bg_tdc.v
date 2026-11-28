// ============================================================================
// Bard Guard Step 4 -- on-chip "surge reader" (voltage-drop sensor).
// Hive Pulse Interactive, 2026-11-28.
//
// A delay-line time-to-digital converter (TDC), the kind researchers used
// on AWS F1 (same Virtex UltraScale+ family) -- see Glamocanin et al.,
// "Are Cloud FPGAs Really Vulnerable to Power Analysis Attacks?" (EPFL).
// NO ring oscillator / combinational loop (AWS can reject those).
//
//   launch FF (toggles every clock)
//     -> coarse delay: NCOARSE LUT1 buffers, tap picked by 'coarse' (host
//        calibration knob, so the edge lands in the middle of the line)
//     -> observable line: NCARRY CARRY8 blocks = 8*NCARRY taps
//     -> capture FFs on the next clock edge (4 ns later at 250 MHz)
// How far the edge got in 4 ns = how fast the logic is right now. When the
// supply voltage dips, logic slows, the edge gets less far -> lower
// reading. Readings are RELATIVE units (taps), not volts.
//
// The CARRY8 outputs are not in monotonic delay order on UltraScale+ (that
// is the EPFL finding). Instead of a priority encoder we COUNT the taps the
// edge reached (popcount), which ignores the order (bubble-proof).
// Rising and falling edges travel at different speeds, so every sample is
// tagged with its polarity and the statistics are kept per polarity
// (p=0: falling-edge samples, p=1: rising-edge samples). Together that is a
// sample every clock (4 ns).
//
// Per polarity, while 'sen' is high: min (deepest dip), max, sum + count
// (average), count below 'thr' (big dips), 16-bin histogram (reading>>5).
// 'sclr' clears everything. Host read port: {p, word[5:0]}:
//   0 min  1 max  2/3 sum lo/hi  4/5 count lo/hi  6/7 below lo/hi
//   8+2b / 9+2b  histogram bin b (b = 0..15) lo/hi
// Simulation: the primitives are replaced by delay models (sim/unisim_sim.v).
// ============================================================================
`timescale 1ns / 1ps

module bg_tdc #(
    parameter NCOARSE = 16,
    parameter NCARRY  = 48      // 384 taps; 48 carry blocks fit one clock region (60 rows)
)(
    input  wire        clk,
    input  wire [3:0]  coarse,
    input  wire [8:0]  thr,
    input  wire        sen,
    input  wire        sclr,
    input  wire [6:0]  raddr,
    output reg  [31:0] rdata
);
    localparam NT = 8 * NCARRY;     // taps

    // ---- control inputs: 2 register stages (may come from another SLR) ----
    (* shreg_extract = "no" *) reg [3:0] coarse_p1, coarse_q;
    (* shreg_extract = "no" *) reg [8:0] thr_p1, thr_q;
    (* shreg_extract = "no" *) reg sen_p1, sen_q, sclr_p1, sclr_q;
    (* shreg_extract = "no" *) reg [6:0] ra_p1, ra_q;
    always @(posedge clk) begin
        coarse_p1 <= coarse; coarse_q <= coarse_p1;
        thr_p1 <= thr; thr_q <= thr_p1;
        sen_p1 <= sen; sen_q <= sen_p1;
        sclr_p1 <= sclr; sclr_q <= sclr_p1;
        ra_p1 <= raddr; ra_q <= ra_p1;
    end

    // ---- the delay line ----
    (* dont_touch = "true" *) reg launch = 1'b0;
    always @(posedge clk) launch <= ~launch;

    (* dont_touch = "true" *) wire [NCOARSE:0] d;
    assign d[0] = launch;
    genvar i;
    generate
        for (i = 0; i < NCOARSE; i = i + 1) begin : coarse_dl
            (* dont_touch = "true" *)
            LUT1 #(.INIT(2'b10)) buf_i (.O(d[i+1]), .I0(d[i]));
        end
    endgenerate
    (* dont_touch = "true" *) wire line_in = d[coarse_q];

    (* dont_touch = "true" *) wire [NT-1:0] co;
    generate
        for (i = 0; i < NCARRY; i = i + 1) begin : obs
            (* dont_touch = "true" *) wire [7:0] cob;   // this block's 8 taps
            (* dont_touch = "true" *)
            CARRY8 #(.CARRY_TYPE("SINGLE_CY8")) c8 (
                .CO(cob), .O(),
                .CI((i == 0) ? line_in : obs[(i == 0) ? 0 : i - 1].cob[7]),
                .CI_TOP(1'b0),
                .DI(8'h00), .S(8'hFF));
            assign co[8*i +: 8] = cob;
        end
    endgenerate

    // ---- capture (timing is intentionally violated here: false path) ----
    (* dont_touch = "true", ASYNC_REG = "TRUE" *) reg [NT-1:0] tdc_cap;
    (* dont_touch = "true", ASYNC_REG = "TRUE" *) reg [NT-1:0] tdc_sync;
    reg pol0, pol1;
    always @(posedge clk) begin
        tdc_cap  <= co;
        pol0     <= launch;     // value launched one clock before capture
        tdc_sync <= tdc_cap;
        pol1     <= pol0;
    end
    // taps the edge reached hold the launched value
    reg [NT-1:0] hit;
    reg          pol2;
    always @(posedge clk) begin
        hit  <= tdc_sync ^ {NT{~pol1}};
        pol2 <= pol1;
    end

    // ---- popcount (pipelined) -> reading 0..NT ----
    wire [$clog2(NT):0] rd_w;
    wire                rd_pol;
    bg_sumtree #(.N(NT), .W(1)) pc (.clk(clk), .din(hit), .vin(pol2), .sum(rd_w), .vout(rd_pol));
    reg [8:0] r;
    reg       rp, rbel;
    reg [4:0] rbin;                  // {polarity, bin}
    reg       rv;                    // sen at this sample
    wire [8:0] rd9 = (rd_w > 511) ? 9'd511 : rd_w[8:0];
    always @(posedge clk) begin
        r    <= rd9;
        rp   <= rd_pol;
        rbel <= (rd9 < thr_q);
        rbin <= {rd_pol, rd9[8:5]};       // 16 bins of 32 taps
        rv   <= sen_q;
    end

    // ---- statistics per polarity ----
    reg [8:0]  smin  [0:1];
    reg [8:0]  smax  [0:1];
    reg [47:0] ssum  [0:1];
    reg [47:0] scnt  [0:1];
    reg [47:0] sbel  [0:1];
    reg [47:0] hist  [0:31];        // [p*16 + bin]
    integer k;
    always @(posedge clk) begin
        if (sclr_q) begin
            for (k = 0; k < 2; k = k + 1) begin
                smin[k] <= 9'h1FF; smax[k] <= 9'd0;
                ssum[k] <= 48'd0; scnt[k] <= 48'd0; sbel[k] <= 48'd0;
            end
            for (k = 0; k < 32; k = k + 1) hist[k] <= 48'd0;
        end else if (rv) begin
            for (k = 0; k < 2; k = k + 1) begin
                if (rp == k[0]) begin
                    if (r < smin[k]) smin[k] <= r;
                    if (r > smax[k]) smax[k] <= r;
                    ssum[k] <= ssum[k] + r;
                    scnt[k] <= scnt[k] + 48'd1;
                    if (rbel) sbel[k] <= sbel[k] + 48'd1;
                end
            end
            for (k = 0; k < 32; k = k + 1)
                if (rbin == k[4:0]) hist[k] <= hist[k] + 48'd1;
        end
    end

    // ---- host read port (registered) ----
    wire       qp = ra_q[6];
    wire [5:0] qw = ra_q[5:0];
    wire [47:0] hv = hist[{qp, qw[4:1] - 4'd4}];
    always @(posedge clk) begin
        case (qw)
            6'd0:  rdata <= {23'd0, smin[qp]};
            6'd1:  rdata <= {23'd0, smax[qp]};
            6'd2:  rdata <= ssum[qp][31:0];
            6'd3:  rdata <= {16'd0, ssum[qp][47:32]};
            6'd4:  rdata <= scnt[qp][31:0];
            6'd5:  rdata <= {16'd0, scnt[qp][47:32]};
            6'd6:  rdata <= sbel[qp][31:0];
            6'd7:  rdata <= {16'd0, sbel[qp][47:32]};
            default: begin
                if (qw >= 6'd8 && qw <= 6'd39)
                    rdata <= qw[0] ? {16'd0, hv[47:32]} : hv[31:0];
                else
                    rdata <= 32'd0;
            end
        endcase
    end
endmodule
