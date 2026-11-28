// ============================================================================
// Bard Guard -- tiled top: NBOXES boxes in parallel, one shared mode.
// Hive Pulse Interactive, Step 3 FPGA design, 2026-11-20.
//
// Every box gets its own drift LFSR seed, so the boxes drift independently
// -- the same as the 1M-box sim, where each box drew its own drift.
//
// The top is plain synthesizable Verilog (no testbench constructs), so the
// same file goes into Vivado for the F2 AFI build and into a small local
// board flow. The host side (AXI-Lite registers for the AWS F2 shell, or
// pins/UART for a local board) is a thin wrapper around this core and is
// NOT in this file yet -- that is the next step after this core checks out.
//
// Outputs a real hardware design can measure:
//   - sw_a_bus / sw_b_bus: the switch nets themselves (toggle activity
//     is what draws dynamic power; Vivado report_power reads it).
//   - guard_bus: which boxes' guards corrected this period.
//   - total_a_edges / total_b_edges: rising-edge counts, whole array.
//   - guard_corrections: total periods where any guard had to act.
//   - err_flat: the phase error each box is running this period
//     (readout for comparing hardware against the sim model).
// ============================================================================
`timescale 1ns / 1ps

module bard_guard_top #(
    parameter NBOXES     = 64,
    parameter PHASE_BITS = 8,
    parameter DRIFT_MAX  = 20,
    parameter GUARD_MAX  = 2
)(
    input  wire               clk,
    input  wire               rst,
    input  wire               run,
    input  wire [1:0]         mode,   // 00 baseline, 01 checkerboard, 10 guard
    output wire [NBOXES-1:0]  sw_a_bus,
    output wire [NBOXES-1:0]  sw_b_bus,
    output wire [NBOXES-1:0]  guard_bus,
    output wire [NBOXES*8-1:0] err_flat,
    // 64-bit: at 125 MHz with 1024 boxes the edge counters pass 2^32
    // in under 3 minutes, so 32 bits would overflow mid-measurement.
    output reg  [63:0]        total_a_edges,
    output reg  [63:0]        total_b_edges,
    output reg  [63:0]        guard_corrections,
    output wire               period_tick
);

    // All boxes share one phase counter rhythm (same clk/reset), so their
    // period ticks coincide; box 0's tick is the array's tick.
    wire [NBOXES-1:0] tick_bus;
    assign period_tick = tick_bus[0];

    genvar i;
    generate
        for (i = 0; i < NBOXES; i = i + 1) begin : boxes
            bard_guard_box #(
                .PHASE_BITS (PHASE_BITS),
                .DRIFT_MAX  (DRIFT_MAX),
                .GUARD_MAX  (GUARD_MAX),
                .SEED       (8'h01 + i*8'h25)   // distinct nonzero seed per box
            ) box_i (
                .clk          (clk),
                .rst          (rst),
                .mode         (mode),
                .run          (run),
                .sw_a         (sw_a_bus[i]),
                .sw_b         (sw_b_bus[i]),
                .guard_active (guard_bus[i]),
                .err_steps    (err_flat[i*8 +: 8]),
                .period_tick  (tick_bus[i])
            );
        end
    endgenerate

    // ---- edge / correction counters (the activity readout) ----
    reg [NBOXES-1:0] prev_a, prev_b, prev_guard;
    integer j;
    integer c;

    function integer count_ones;
        input [NBOXES-1:0] v;
        integer k;
        begin
            count_ones = 0;
            for (k = 0; k < NBOXES; k = k + 1)
                if (v[k]) count_ones = count_ones + 1;
        end
    endfunction

    always @(posedge clk or posedge rst) begin
        if (rst) begin
            prev_a <= {NBOXES{1'b0}};
            prev_b <= {NBOXES{1'b0}};
            prev_guard <= {NBOXES{1'b0}};
            total_a_edges <= 64'd0;
            total_b_edges <= 64'd0;
            guard_corrections <= 64'd0;
        end else if (run) begin
            prev_a <= sw_a_bus;
            prev_b <= sw_b_bus;
            prev_guard <= guard_bus;
            total_a_edges <= total_a_edges + count_ones(sw_a_bus & ~prev_a);
            total_b_edges <= total_b_edges + count_ones(sw_b_bus & ~prev_b);
            // count one correction per box per period where its guard acts
            if (period_tick)
                guard_corrections <= guard_corrections + count_ones(guard_bus);
        end
    end

endmodule
