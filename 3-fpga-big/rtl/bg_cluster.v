// ============================================================================
// Bard Guard Step 4 -- cluster: CL boxes sharing one phase counter copy,
// plus a serial counter that adds up the boxes' per-period flags.
// Hive Pulse Interactive, 2026-11-28.
//
// Control comes in already pipelined from bg_group.v (same delay to every
// cluster, so all clusters stay in lock-step). Inside the cluster:
//   * ph       local copy of the phase counter, steps on 'step' when the
//              group is enabled (frozen = boxes static when disabled)
//   * ptick    'tick' gated by enable -> boxes load their new drift
//   * cap      'tick' (ungated) -> boxes capture their flags
//   * a serial scan over the CL boxes (a CL:1 mux per flag) right after
//     each period boundary; finishes in CL+2 clocks, well inside the
//     shortest period (256 clocks). Results: cnt_a/cnt_b/cnt_g + done.
// BASE = global index of this cluster's first box (for unique LFSR seeds).
// ============================================================================
`timescale 1ns / 1ps

module bg_cluster #(
    parameter CL   = 64,
    parameter BASE = 0
)(
    input  wire        clk,
    input  wire        rst,
    input  wire        en,
    input  wire        inv,
    input  wire        gmode,
    input  wire [1:0]  dsel,
    input  wire [2:0]  gmax,
    input  wire        legacy,     // 1 = drift generator steps every clock
    input  wire        step,
    input  wire        tick,
    output reg  [$clog2(CL+1)-1:0] cnt_a,
    output reg  [$clog2(CL+1)-1:0] cnt_b,
    output reg  [$clog2(CL+1)-1:0] cnt_g,
    output reg         done
);
    localparam CW = $clog2(CL+1);
    localparam IW = (CL > 1) ? $clog2(CL) : 1;

    // local registered copies (fanout relief; same latency everywhere)
    (* max_fanout = 64 *) reg rst_q, en_q, inv_q, gmode_q, legacy_q, step_q, tick_q;
    (* max_fanout = 64 *) reg [1:0] dsel_q;
    (* max_fanout = 64 *) reg [2:0] gmax_q;
    always @(posedge clk) begin
        rst_q <= rst; en_q <= en; inv_q <= inv; gmode_q <= gmode;
        legacy_q <= legacy; step_q <= step; tick_q <= tick;
        dsel_q <= dsel; gmax_q <= gmax;
    end

    // shared phase counter copy (kept: one per cluster)
    (* dont_touch = "true", max_fanout = 64 *) reg [7:0] ph;
    always @(posedge clk) begin
        if (rst_q)                 ph <= 8'd0;
        else if (step_q && en_q)   ph <= ph + 8'd1;
    end
    wire ptick   = tick_q & en_q;                 // boxes load new drift
    wire lfsr_ce = legacy_q | tick_q;             // gated by en inside box

    wire [CL-1:0] ca, cb, cg;
    genvar i;
    generate
        for (i = 0; i < CL; i = i + 1) begin : bx
            bg_box #(
                .SEED ((((BASE + i) * 2053) % 65535) + 1)
            ) box_i (
                .clk(clk), .rst(rst_q), .en(en_q), .inv(inv_q),
                .gmode(gmode_q), .dsel(dsel_q), .gmax(gmax_q),
                .lfsr_ce(lfsr_ce), .ptick(ptick), .ph(ph), .cap(tick_q),
                .ca(ca[i]), .cb(cb[i]), .cg(cg[i])
            );
        end
    endgenerate

    // serial scan of the captured flags (starts the clock after capture)
    reg          scanning;
    reg [IW-1:0] idx;
    reg [CW-1:0] acc_a, acc_b, acc_g;
    reg          last;
    always @(posedge clk) begin
        done <= 1'b0;
        if (rst_q) begin
            scanning <= 1'b0; idx <= 0; last <= 1'b0;
            acc_a <= 0; acc_b <= 0; acc_g <= 0;
            cnt_a <= 0; cnt_b <= 0; cnt_g <= 0;
        end else if (tick_q) begin
            // flags are captured on this same edge; start next clock
            scanning <= 1'b1; idx <= 0; last <= 1'b0;
            acc_a <= 0; acc_b <= 0; acc_g <= 0;
        end else if (scanning) begin
            acc_a <= acc_a + ca[idx];
            acc_b <= acc_b + cb[idx];
            acc_g <= acc_g + cg[idx];
            if (idx == CL-1) begin
                scanning <= 1'b0;
                last     <= 1'b1;
            end else
                idx <= idx + 1'b1;
        end else if (last) begin
            last  <= 1'b0;
            cnt_a <= acc_a; cnt_b <= acc_b; cnt_g <= acc_g;
            done  <= 1'b1;
        end
    end

endmodule
