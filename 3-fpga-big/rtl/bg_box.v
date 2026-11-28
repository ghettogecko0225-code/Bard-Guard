// ============================================================================
// Bard Guard Step 4 (BIG TEST) -- one box: two switches + a tiny guard.
// Hive Pulse Interactive, 2026-11-28.
//
// Same behaviour as step3/rtl/bard_guard_box.v (the box that passed on F2
// silicon 3x), re-written lean so 32,768 of them fit on the VU47P:
//   * The phase counter is SHARED per cluster (bg_cluster.v) and passed in;
//     every box still has its OWN switch flip-flops (sw_a, sw_b), its own
//     drift generator and its own guard.
//   * Switch B: instead of a subtractor (ph - err), B is a flip-flop that is
//     set when ph[6:0] == err and cleared when ph[6:0] == err again in the
//     second half -- i.e. B = A delayed by err steps. Exactly the same
//     waveform as step3 for err < 128 (err here is at most 20).
//   * Drift: 16-bit LFSR per box (unique seed per box -- an 8-bit LFSR only
//     has 255 states, so 32,768 boxes would repeat), mapped to 0..20 steps
//     with a 64-entry table floor(i*21/64) (each value 3x, 0 is 4x: within
//     1/64 of uniform, same range as step3's lfsr % 21).
//   * Runtime knobs (from the host, through bg_cluster):
//       dsel   drift amount: 0 none, 1 half (0..10), 2/3 full (0..20)
//       gmax   guard clamp in steps (1..7; step3 used 2)
//       inv    0 = baseline (B in phase with A), 1 = checkerboard/guard
//       gmode  1 = guard active (clamp drift to gmax)
//       lfsr_ce  when the drift generator steps (once per period = quiet,
//                every clock = step3 behaviour)
//   * en=0 (group switched off): nothing in the box moves; outputs static.
// Edge / guard flags go to the cluster's serial counter (no wide adders).
// ============================================================================
`timescale 1ns / 1ps

module bg_box #(
    parameter [15:0] SEED = 16'h0001      // nonzero, unique per box
)(
    input  wire       clk,
    input  wire       rst,                // synchronous, active high
    input  wire       en,                 // group enable
    input  wire       inv,                // 0 baseline, 1 anti-phase
    input  wire       gmode,              // 1 = guard mode
    input  wire [1:0] dsel,               // drift amount
    input  wire [2:0] gmax,               // guard clamp, steps
    input  wire       lfsr_ce,            // drift generator step enable
    input  wire       ptick,              // period boundary (load new drift)
    input  wire [7:0] ph,                 // shared phase (cluster copy)
    input  wire       cap,                // capture flags for the counter
    output reg        ca,                 // captured: A rose this period
    output reg        cb,                 // captured: B rose this period
    output reg        cg                  // captured: guard acted this period
);

    // ---- drift generator: 16-bit Fibonacci LFSR x^16+x^15+x^13+x^4+1 ----
    reg [15:0] lfsr;
    wire fb = lfsr[15] ^ lfsr[14] ^ lfsr[12] ^ lfsr[3];

    function [4:0] drift_rom;            // floor(i*21/64), i = 0..63
        input [5:0] i;
        begin
            drift_rom = (i * 21) >> 6;
        end
    endfunction

    reg [4:0] nd;                        // next-period drift (pipelined)
    reg [4:0] err;                       // phase error applied to B
    reg       gflag;                     // guard clamped this period
    wire [4:0] rom = drift_rom(lfsr[5:0]);
    wire [4:0] gm5 = {2'b00, gmax};
    wire       gact = gmode && (nd > gm5);

    always @(posedge clk) begin
        if (rst) begin
            lfsr  <= SEED;
            nd    <= 5'd0;
            err   <= 5'd0;
            gflag <= 1'b0;
        end else begin
            if (en && lfsr_ce)
                lfsr <= {lfsr[14:0], fb};
            nd <= (dsel[1]) ? rom : (dsel[0] ? {1'b0, rom[4:1]} : 5'd0);
            if (en && ptick) begin
                err   <= gact ? gm5 : nd;
                gflag <= gact;
            end
        end
    end

    // ---- the two switches (real flip-flops, kept) ----
    (* dont_touch = "true" *) reg sw_a;
    (* dont_touch = "true" *) reg sw_b;
    reg sw_aq, sw_bq;                    // previous value, for edge detect
    reg sa, sb;                          // sticky "rose this period"
    wire match = en && (ph[6:5] == 2'b00) && (ph[4:0] == err);

    always @(posedge clk) begin
        if (rst) begin
            sw_a  <= 1'b1;               // ph = 0 -> A high
            sw_aq <= 1'b1;
            sw_b  <= ~inv;               // ph = 0, err = 0: B = A (baseline)
            sw_bq <= ~inv;               //   or B = not A (anti-phase)
            sa <= 1'b0; sb <= 1'b0;
            ca <= 1'b0; cb <= 1'b0; cg <= 1'b0;
        end else begin
            sw_a  <= ~ph[7];
            if (match)
                sw_b <= (~ph[7]) ^ inv;
            sw_aq <= sw_a;
            sw_bq <= sw_b;
            if (cap) begin
                ca <= sa | (sw_a & ~sw_aq);
                cb <= sb | (sw_b & ~sw_bq);
                cg <= gflag & en;
                sa <= 1'b0;
                sb <= 1'b0;
            end else begin
                sa <= sa | (sw_a & ~sw_aq);
                sb <= sb | (sw_b & ~sw_bq);
            end
        end
    end

endmodule
