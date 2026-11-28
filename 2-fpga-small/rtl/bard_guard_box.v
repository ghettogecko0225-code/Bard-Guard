// ============================================================================
// Bard Guard -- one tiled box: two switches + a tiny guard.
// Hive Pulse Interactive, Step 3 FPGA design, 2026-11-20.
//
// Maps 1:1 onto the 1M-box simulation model (2026-11-19):
//   - One period = 2^PHASE_BITS clocks. Switch A is a 50% square wave.
//   - Switch B is A shifted by a phase error ("thermal drift").
//   - Baseline:    B nominally IN phase with A. Power = 2*cos^2(d/2).
//   - Checkerboard: B nominally 180 deg from A. Power = 2*sin^2(d/2).
//   - Guard:       clamps the drift to GUARD_MAX steps (~0.05 rad).
//   - Drift d is re-drawn every period from an LFSR, 0..DRIFT_MAX steps
//     (DRIFT_MAX = 20 steps = 0.49 rad, matching the sim's Uniform(0,0.5)).
//   - 1 phase step = 2*pi/256 = 0.0245 rad, so 2 steps = 0.049 rad.
//
// The guard models the FUNCTION (clamp the phase error). In real gates it
// is a tiny phase inverter + wire (~2 transistors); the RTL here uses a
// comparator + mux, which is the honest synthesizable equivalent. Its real
// power overhead is what the hardware run must measure -- the sim only
// assumed 10% (0.20 units), and that assumption is what made the
// wall-powered guard worse than checkerboard alone.
// ============================================================================
`timescale 1ns / 1ps

module bard_guard_box #(
    parameter PHASE_BITS = 8,    // 256 phase steps per period
    parameter DRIFT_MAX  = 20,   // max drift, steps (~0.5 rad)
    parameter GUARD_MAX  = 2,    // guard clamp, steps (~0.05 rad)
    parameter SEED       = 8'h01 // nonzero; each tiled box gets its own
)(
    input  wire       clk,
    input  wire       rst,
    input  wire [1:0] mode,          // 00 baseline, 01 checkerboard, 10 guard
    input  wire       run,
    output wire       sw_a,          // switch A ("Black")
    output wire       sw_b,          // switch B ("White")
    output wire       guard_active,  // high in periods where the guard corrected
    output wire [7:0] err_steps,     // phase error applied to B this period
    output wire       period_tick    // pulses on the last clock of each period
);

    // ---- phase counter: one full period = 2^PHASE_BITS clocks ----
    reg [PHASE_BITS-1:0] ph;
    always @(posedge clk or posedge rst) begin
        if (rst)
            ph <= {PHASE_BITS{1'b0}};
        else if (run)
            ph <= ph + 1'b1;
    end
    assign period_tick = (ph == {PHASE_BITS{1'b1}});

    // ---- drift: 8-bit LFSR, re-sampled once per period ----
    // Fibonacci LFSR, taps x^8 + x^6 + x^5 + x^4 + 1. Never all-zero
    // as long as SEED is nonzero.
    reg [7:0] lfsr;
    reg [7:0] drift;
    wire lfsr_fb = lfsr[7] ^ lfsr[5] ^ lfsr[4] ^ lfsr[3];
    always @(posedge clk or posedge rst) begin
        if (rst) begin
            lfsr  <= SEED;
            drift <= 8'd0;
        end else if (run) begin
            lfsr <= {lfsr[6:0], lfsr_fb};
            if (period_tick)
                drift <= lfsr % (DRIFT_MAX + 1);
        end
    end

    // ---- guard: clamp the drift, report when it had to act ----
    wire [7:0] guard_max8 = GUARD_MAX;
    wire [7:0] err_eff = (mode == 2'b10 && drift > guard_max8) ? guard_max8 : drift;
    assign err_steps    = err_eff;
    assign guard_active = (mode == 2'b10) && (drift > GUARD_MAX);

    // ---- the two switches ----
    // A: rises at phase 0, falls at phase 128.
    assign sw_a = (ph < (1 << (PHASE_BITS - 1)));
    // B: A shifted by err_eff, then either in phase (baseline) or
    // inverted (checkerboard / guard).
    wire [PHASE_BITS-1:0] ph_b = ph - err_eff[PHASE_BITS-1:0];
    wire sw_b_raw = (ph_b < (1 << (PHASE_BITS - 1)));
    assign sw_b = (mode == 2'b00) ? sw_b_raw : ~sw_b_raw;

endmodule
